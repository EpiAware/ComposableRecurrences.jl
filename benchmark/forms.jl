# The operators in the input forms they accept, each against a plain loop and
# that loop's gradient written by hand, timed by `cost.jl`.
#
#   taskset -c 3 julia --project=test/ad benchmark/forms.jl out.tsv [regex] \
#       [k/n]
#
# A case is named `function: kernel, gain, coupling, strata`. The loss is the
# sum of the output, differentiated in every array and number the call
# takes. The loops are what a careful user would write: strata that do not
# mix run one after another as series, and strata that mix run together,
# strata first. The regex picks cases by name, and `k/n` the `k`th of `n`
# parts.
include("cost.jl")
using ComposableRecurrences
using ComposableRecurrences: ComposableRecurrences as CR
using LinearAlgebra: I

const PICK = length(ARGS) > 1 ? Regex(ARGS[2]) : r""
const PART = length(ARGS) > 2 ? parse.(Int, split(ARGS[3], '/')) : [1, 1]
const SEEN = Ref(0)
function case(make, name; kw...)
    occursin(PICK, name) || return nothing
    SEEN[] += 1
    mod1(SEEN[], PART[2]) == PART[1] || return nothing
    cost(make, name; kw...)
    save_rows(ARGS[1])
    return nothing
end

# == The inputs ==

kernel_of(n) = (k = [exp(-0.3l) for l in 1:n]; k ./ sum(k))
kernels_of(S, L) = repeat(kernel_of(L)', S) .* (1 .+ 0.1 .* (1:S) ./ S)
mixing(S) = [(i == j ? 0.8 : 0.0) + 0.2 / S for i in 1:S, j in 1:S]
kernel_input(form, S, L) = form == "shared" ? kernel_of(L) : kernels_of(S, L)
function gain_input(form, S, T, value)
    form == "number" && return value
    form == "vector" && return fill(value, T)
    form == "per stratum" && return fill(value, S)
    return fill(value, S, T)
end
wrapper(form) = form == "per stratum" ? PerStratum : identity

# How a gain is read at stratum `s` and time `t`, and how a cotangent adds
# into it. The form is a type, so that a loop is compiled for it.
struct Fixed end
struct ByTime end
struct ByStratum end
struct ByBoth end
gain_form(form) = form == "number" ? Fixed() : form == "vector" ? ByTime() :
    form == "per stratum" ? ByStratum() : ByBoth()
Base.@propagate_inbounds at(::Fixed, g, s, t) = g
Base.@propagate_inbounds at(::ByTime, g, s, t) = g[t]
Base.@propagate_inbounds at(::ByStratum, g, s, t) = g[s]
Base.@propagate_inbounds at(::ByBoth, g, s, t) = g[s, t]
Base.@propagate_inbounds add!(::Fixed, ḡ, v, s, t) = (ḡ[] += v)
Base.@propagate_inbounds add!(::ByTime, ḡ, v, s, t) = (ḡ[t] += v)
Base.@propagate_inbounds add!(::ByStratum, ḡ, v, s, t) = (ḡ[s] += v)
Base.@propagate_inbounds add!(::ByBoth, ḡ, v, s, t) = (ḡ[s, t] += v)

nlag(k::AbstractVector) = length(k)
nlag(k::AbstractMatrix) = size(k, 2)
Base.@propagate_inbounds at_lag(k::AbstractVector, s, l) = k[l]
Base.@propagate_inbounds at_lag(k::AbstractMatrix, s, l) = k[s, l]
# Stratum `s`'s kernel into `buf`, and its cotangent out of it.
row!(buf, k::AbstractVector, s) = copyto!(buf, k)
row!(buf, k::AbstractMatrix, s) = (buf .= view(k, s, :))
add_row!(k̄::AbstractVector, buf, s) = (k̄ .+= buf)
add_row!(k̄::AbstractMatrix, buf, s) = (view(k̄, s, :) .+= buf)
row!(buf, h::AbstractVector, s, L) = copyto!(buf, 1, h, 1, L)
row!(buf, h::AbstractMatrix, s, L) = (view(buf, 1:L) .= view(h, s, :))
add_row!(h̄::AbstractVector, buf, s, L) = (h̄ .+= view(buf, 1:L))
add_row!(h̄::AbstractMatrix, buf, s, L) = (view(h̄, s, :) .+= view(buf, 1:L))
reset!(g::Tuple) = foreach(v -> v isa Ref ? (v[] = 0) : fill!(v, 0), g)

# == Recurrences ==

# Strata that do not mix: one series after another, times the number `c`.
function series_run!(y, p, k, form, g, c, s, L, T)
    @inbounds for t in 1:T
        q = zero(eltype(y))
        @simd for l in 1:L
            q += k[l] * y[L + t - l]
        end
        p[t] = q
        y[L + t] = at(form, g, s, t) * c * q
    end
    return nothing
end
function series_loss(k, form, g, h, c, S, T)
    L = nlag(k)
    y, p, kr = zeros(L + T), zeros(T), zeros(L)
    total = 0.0
    for s in 1:S
        row!(kr, k, s)
        row!(y, h, s, L)
        series_run!(y, p, kr, form, g, c, s, L, T)
        @inbounds @simd for t in 1:T
            total += y[L + t]
        end
    end
    return total
end
function series_grad!(k̄, ḡ, h̄, c̄, k, form, g, h, c, S, T)
    L = nlag(k)
    y, p, kr = zeros(L + T), zeros(T), zeros(L)
    ȳ, kb = zeros(L + T), zeros(L)
    for s in 1:S
        row!(kr, k, s)
        row!(y, h, s, L)
        series_run!(y, p, kr, form, g, c, s, L, T)
        fill!(view(ȳ, 1:L), 0)
        fill!(view(ȳ, (L + 1):(L + T)), 1)
        fill!(kb, 0)
        @inbounds for t in T:-1:1
            v̄ = ȳ[L + t]
            r = at(form, g, s, t)
            add!(form, ḡ, v̄ * c * p[t], s, t)
            c̄[] += v̄ * r * p[t]
            q̄ = v̄ * r * c
            @simd for l in 1:L
                kb[l] += q̄ * y[L + t - l]
                ȳ[L + t - l] += q̄ * kr[l]
            end
        end
        add_row!(k̄, kb, s)
        add_row!(h̄, ȳ, s, L)
    end
    return nothing
end
# Strata mixed by the matrix `K`.
function mixed_run!(y, P, k, form, g, K, S, L, T)
    @inbounds for t in 1:T
        for l in 1:L
            @simd for s in 1:S
                P[s, t] += at_lag(k, s, l) * y[s, L + t - l]
            end
        end
        for j in 1:S
            @simd for i in 1:S
                y[i, L + t] += K[i, j] * P[j, t]
            end
        end
        @simd for s in 1:S
            y[s, L + t] *= at(form, g, s, t)
        end
    end
    return nothing
end
function mixed_loss(k, form, g, h, K, S, T)
    L = nlag(k)
    y, P = zeros(S, L + T), zeros(S, T)
    copyto!(y, h)
    mixed_run!(y, P, k, form, g, K, S, L, T)
    return sum(view(y, :, (L + 1):(L + T)))
end
function mixed_grad!(k̄, ḡ, h̄, K̄, k, form, g, h, K, S, T)
    L = nlag(k)
    y, P = zeros(S, L + T), zeros(S, T)
    copyto!(y, h)
    mixed_run!(y, P, k, form, g, K, S, L, T)
    ȳ, q̄, p̄ = zeros(S, L + T), zeros(S), zeros(S)
    fill!(view(ȳ, :, (L + 1):(L + T)), 1)
    @inbounds for t in T:-1:1
        for s in 1:S
            r = at(form, g, s, t)
            q̄[s] = ȳ[s, L + t] * r
            add!(form, ḡ, ȳ[s, L + t] * y[s, L + t] / r, s, t)
        end
        for j in 1:S
            a = 0.0
            @simd for i in 1:S
                a += K[i, j] * q̄[i]
                K̄[i, j] += q̄[i] * P[j, t]
            end
            p̄[j] = a
        end
        for l in 1:L
            @simd for s in 1:S
                ȳ[s, L + t - l] += p̄[s] * at_lag(k, s, l)
            end
            kernel_back!(k̄, p̄, y, l, L + t - l, S)
        end
    end
    copyto!(h̄, view(ȳ, :, 1:L))
    return nothing
end
function kernel_back!(k̄::AbstractVector, p̄, y, l, c, S)
    a = 0.0
    @inbounds @simd for s in 1:S
        a += p̄[s] * y[s, c]
    end
    @inbounds k̄[l] += a
    return nothing
end
function kernel_back!(k̄::AbstractMatrix, p̄, y, l, c, S)
    @inbounds @simd for s in 1:S
        k̄[s, l] += p̄[s] * y[s, c]
    end
    return nothing
end

for L in (1, 14), S in (0, 1, 5, 50), kernel in ("shared", "per stratum"),
        gain in ("number", "vector", "per stratum", "matrix"),
        coupling in ("none", "scaled", "dense")

    # `S == 0` is a bare series: vectors in, a vector out.
    S == 0 && (kernel == "shared" && coupling != "dense" || continue)
    S == 0 && gain in ("per stratum", "matrix") && continue
    S > 0 && gain == "vector" && continue
    S == 1 && coupling == "dense" && continue
    name = string(
        "Recurrence: ", kernel, " kernel of ", L, ", ", gain, " gain, ",
        coupling, " coupling, ", S == 0 ? "series" : "S = $S"
    )
    case(name) do T
        n = max(S, 1)
        k = kernel_input(kernel, n, L)
        g = gain_input(gain, n, T, 1.02)
        h = S == 0 ? ones(L) : ones(n, L)
        kwrap, gwrap, form = wrapper(kernel), wrapper(gain), gain_form(gain)
        loss(k, g, h, C) = sum(
            Recurrence(kwrap(k); coupling = C)(gwrap(g); history = h, stop = T)
        )
        if coupling == "none"
            unused = Ref(0.0)
            (;
                f = (k, g, h) -> loss(k, g, h, I),
                hand = (k, g, h) -> series_loss(k, form, g, h, 1.0, n, T),
                x = (k, g, h), hand_ad = false,
                hand_grad! = (d, k, g, h) -> begin
                    reset!(d)
                    series_grad!(d..., unused, k, form, g, h, 1.0, n, T)
                end,
            )
        elseif coupling == "scaled"
            (;
                f = (k, g, h, c) -> loss(k, g, h, c * I),
                hand = (k, g, h, c) -> series_loss(k, form, g, h, c, n, T),
                x = (k, g, h, 0.98), hand_ad = false,
                hand_grad! = (d, k, g, h, c) -> begin
                    reset!(d)
                    series_grad!(d..., k, form, g, h, c, n, T)
                end,
            )
        else
            (;
                f = loss,
                hand = (k, g, h, K) -> mixed_loss(k, form, g, h, K, n, T),
                x = (k, g, h, mixing(n)), hand_ad = false,
                hand_grad! = (d, k, g, h, K) -> begin
                    reset!(d)
                    mixed_grad!(d..., k, form, g, h, K, n, T)
                end,
            )
        end
    end
end

# == Convolutions ==

# Each stratum as a series, summed over its lags and then over time.
function convolve_loss(k, x, form, g, S, T)
    D = nlag(k)
    kr, xr = zeros(D), zeros(T)
    total = 0.0
    for s in 1:S
        row!(kr, k, s)
        row!(xr, x, s, T)
        @inbounds for t in 1:T
            y = 0.0
            @simd for l in 0:(min(D, t) - 1)
                y += kr[l + 1] * xr[t - l]
            end
            total += at(form, g, s, t) * y
        end
    end
    return total
end
function convolve_grad!(k̄, x̄, ḡ, k, x, form, g, S, T)
    D = nlag(k)
    kr, xr, kb, xb = zeros(D), zeros(T), zeros(D), zeros(T)
    for s in 1:S
        row!(kr, k, s)
        row!(xr, x, s, T)
        fill!(kb, 0)
        fill!(xb, 0)
        @inbounds for t in 1:T
            y, r = 0.0, at(form, g, s, t)
            @simd for l in 0:(min(D, t) - 1)
                y += kr[l + 1] * xr[t - l]
                kb[l + 1] += r * xr[t - l]
                xb[t - l] += r * kr[l + 1]
            end
            add!(form, ḡ, y, s, t)
        end
        add_row!(k̄, kb, s)
        add_row!(x̄, xb, s, T)
    end
    return nothing
end
for D in (1, 7, 30), S in (0, 1, 5, 50), kernel in ("shared", "per stratum"),
        gain in ("no", "number", "vector", "matrix")

    S == 0 && (kernel == "shared" && gain != "matrix" || continue)
    S > 0 && gain == "vector" && continue
    name = string(
        "Convolution: ", kernel, " kernel of ", D, ", ", gain, " gain, ",
        S == 0 ? "series" : "S = $S"
    )
    case(name) do T
        n = max(S, 1)
        k = kernel_input(kernel, n, D)
        dims = S == 0 ? (T,) : (n, T)
        x = 1 .+ 0.1 .* sin.(reshape(1:prod(dims), dims))
        kwrap = wrapper(kernel)
        form = gain == "no" ? Fixed() : gain_form(gain)
        unused = Ref(0.0)
        if gain == "no"
            (;
                f = (k, x) -> sum(Convolution(kwrap(k))(x)),
                hand = (k, x) -> convolve_loss(k, x, form, 1.0, n, T),
                x = (k, x), hand_ad = false,
                hand_grad! = (d, k, x) -> begin
                    reset!(d)
                    convolve_grad!(d..., unused, k, x, form, 1.0, n, T)
                end,
            )
        else
            g = gain_input(gain, n, T, 0.9)
            (;
                f = (k, x, g) -> sum(Convolution(kwrap(k))(x; gain = g)),
                hand = (k, x, g) -> convolve_loss(k, x, form, g, n, T),
                x = (k, x, g), hand_ad = false,
                hand_grad! = (d, k, x, g) -> begin
                    reset!(d)
                    convolve_grad!(d..., k, x, form, g, n, T)
                end,
            )
        end
    end
end

# == Growth ==

# The rate `r` at which `g * sum(k[l] * exp(-r * l))` is one, by Newton
# steps on its logarithm, and the two sums at the root.
function rate_of(k, g)
    r = m = d = 0.0
    for _ in 1:50
        m = d = 0.0
        @inbounds @simd for l in eachindex(k)
            e = k[l] * exp(-r * l)
            m += e
            d += l * e
        end
        Δ = log(g * m) * m / d
        r += Δ
        abs(Δ) < 1.0e-10 && break
    end
    return r, m, d
end
function rates_loss(k, form, g, c, S)
    kr = zeros(nlag(k))
    total = 0.0
    for s in 1:S
        row!(kr, k, s)
        total += first(rate_of(kr, c * at(form, g, s, 1)))
    end
    return total
end
function rates_grad!(k̄, ḡ, k, form, g, c, S)
    kr = zeros(nlag(k))
    for s in 1:S
        row!(kr, k, s)
        r, m, d = rate_of(kr, c * at(form, g, s, 1))
        for l in eachindex(kr)
            kr[l] = exp(-r * l) / d
        end
        add_row!(k̄, kr, s)
        add!(form, ḡ, m / (at(form, g, s, 1) * d), s, 1)
    end
    return nothing
end
for L in (5, 14), S in (1, 5, 50), kernel in ("shared", "per stratum"),
        gain in ("number", "per stratum"),
        coupling in ("none", "scaled", "dense")

    S == 1 && coupling == "dense" && continue
    name = string(
        "growth: ", kernel, " kernel of ", L, ", ", gain, " gain, ",
        coupling, " coupling, S = ", S
    )
    case(name; ns = (1, 1)) do _
        k = kernel_input(kernel, S, L)
        g = gain == "number" ? 1.5 : 1.5 .+ 0.01 .* (1:S)
        g = g isa Number ? g : collect(g)
        # A shared kernel and gain have one rate, whatever the strata.
        n = kernel == "shared" && gain == "number" ? 1 : S
        kwrap, gwrap, form = wrapper(kernel), wrapper(gain), gain_form(gain)
        c = coupling == "scaled" ? 0.98 : 1.0
        C = coupling == "none" ? I : coupling == "scaled" ? c * I : mixing(S)
        rec(k) = Recurrence(kwrap(k); coupling = C)
        f(k, g) = sum(CR.growth(rec(k), gwrap(g)).rate)
        coupling == "dense" && return (; f, hand = nothing, x = (k, g))
        (;
            f, hand = (k, g) -> rates_loss(k, form, g, c, n), x = (k, g),
            hand_ad = false,
            hand_grad! = (d, k, g) -> begin
                reset!(d)
                rates_grad!(d..., k, form, g, c, n)
            end,
        )
    end
end
print_table()
