# The public functions in the input forms they accept, each against a plain
# loop, timed by `cost.jl`.
#
#   taskset -c 3 julia --project=test/ad benchmark/forms.jl out.tsv [regex] [k/n]
#
# A case is named `function: kernel, gain, coupling, strata`. The loss is the
# sum of the output, differentiated in every number the call takes. The
# loops are what a careful user would write: typed, strata first, with
# `@simd` over the longer axis. The regex picks cases by name, and `k/n` the
# `k`th of `n` parts.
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

# == Reading the parameters ==

# Consecutive pieces of the parameter vector `θ`, of the sizes `dims`; a size
# of `()` is a number.
function pieces(θ, dims...)
    o = Ref(0)
    return map(dims) do d
        n = prod(d)
        r = (o[] + 1):(o[] += n)
        d === () ? θ[first(r)] : length(d) == 1 ? θ[r] : reshape(θ[r], d)
    end
end
kernel_of(n) = (k = [exp(-0.3l) for l in 1:n]; k ./ sum(k))
kernels_of(S, L) = repeat(kernel_of(L)', S) .* (1 .+ 0.1 .* (1:S) ./ S)
mixing(S) = [(i == j ? 0.8 : 0.0) + 0.2 / S for i in 1:S, j in 1:S]

# One entry of an input in any of its forms.
@inline at(x::Number, s, t) = x
@inline at(x::AbstractVector, s, t) = @inbounds x[t]
@inline at(x::AbstractMatrix, s, t) = @inbounds x[s, t]
@inline at(x::PerStratum, s, t) = @inbounds x.x[s]

# == Recurrences ==

# One series.
function loop_series(k, g, c, h, T)
    L = length(k)
    y = Vector{eltype(k)}(undef, L + T)
    copyto!(y, h)
    @inbounds for t in 1:T
        p = zero(eltype(k))
        @simd for l in 1:L
            p += k[l] * y[L + t - l]
        end
        y[L + t] = at(g, 1, t) * c * p
    end
    return sum(view(y, (L + 1):(L + T)))
end
# Strata, mixed by the number or matrix `K`.
kernel_at(k::AbstractVector, s, l) = @inbounds k[l]
kernel_at(k::AbstractMatrix, s, l) = @inbounds k[s, l]
nlag(k::AbstractVector) = length(k)
nlag(k::AbstractMatrix) = size(k, 2)
mix!(q, c::Number, p) = (q .= c .* p; nothing)
function mix!(q, K::AbstractMatrix, p)
    fill!(q, 0)
    @inbounds for j in axes(K, 2)
        @simd for i in axes(K, 1)
            q[i] += K[i, j] * p[j]
        end
    end
    return nothing
end
function loop_strata(k, g, K, h, S, T)
    L = nlag(k)
    y = Matrix{eltype(k)}(undef, S, L + T)
    copyto!(y, h)
    p, q = zeros(eltype(k), S), zeros(eltype(k), S)
    @inbounds for t in 1:T
        fill!(p, 0)
        for l in 1:L
            @simd for s in 1:S
                p[s] += kernel_at(k, s, l) * y[s, L + t - l]
            end
        end
        mix!(q, K, p)
        @simd for s in 1:S
            y[s, L + t] = at(g, s, t) * q[s]
        end
    end
    return sum(view(y, :, (L + 1):(L + T)))
end

# Strata that do not mix, each run as a series of its own, time first.
kernel_row(k::AbstractVector, s) = k
kernel_row(k::AbstractMatrix, s) = k[s, :]
gain_row(g::Number, s) = g
gain_row(g::PerStratum, s) = @inbounds g.x[s]
gain_row(g::AbstractMatrix, s) = g[s, :]
function loop_strata(k, g, c::Number, h, S, T)
    total = zero(eltype(k))
    for s in 1:S
        total += loop_series(
            kernel_row(k, s), gain_row(g, s), c, view(h, s, :), T
        )
    end
    return total
end

for L in (1, 14), S in (0, 1, 5, 50), kernel in ("shared", "per stratum"),
        gain in ("number", "vector", "per stratum", "matrix"),
        coupling in ("none", "scaled", "dense")

    # `S == 0` is a bare series: vectors in, a vector out.
    S == 0 && (kernel == "shared" && coupling != "dense" || continue)
    S == 0 && gain in ("per stratum", "matrix") && continue
    S > 0 && gain == "vector" && continue
    S == 1 && coupling == "dense" && continue
    name = "Recurrence: $kernel kernel of $L, $gain gain, $coupling coupling, " *
        (S == 0 ? "series" : "S = $S")
    case(name) do T
        n = max(S, 1)
        ks = kernel == "shared" ? (L,) : (n, L)
        gs = gain == "number" ? () : gain == "vector" ? (T,) :
            gain == "per stratum" ? (n,) : (n, T)
        hs = S == 0 ? (L,) : (n, L)
        cs = coupling == "dense" ? (n, n) : ()
        split(θ) = pieces(θ, ks, gs, hs, cs)
        k0 = kernel == "shared" ? kernel_of(L) : kernels_of(n, L)
        x = [
            vec(k0); fill(1.02, prod(gs)); ones(prod(hs));
            coupling == "dense" ? vec(mixing(n)) : [0.98]
        ]
        wrap = kernel == "shared" ? identity : PerStratum
        gwrap = gain == "per stratum" ? PerStratum : identity
        cwrap = coupling == "none" ? (c -> I) : coupling == "scaled" ?
            (c -> c * I) : identity
        one_if = coupling == "none" ? (c -> 1.0) : identity
        flat = gain == "number" ? identity : gain == "per stratum" ? only : vec
        function f(θ)
            k, g, h, c = split(θ)
            r = Recurrence(wrap(k); coupling = cwrap(c))
            return sum(r(gwrap(g); history = h, stop = T))
        end
        hand = if n == 1
            function (θ)
                k, g, h, c = split(θ)
                return loop_series(vec(k), flat(g), one_if(c), vec(h), T)
            end
        else
            function (θ)
                k, g, h, c = split(θ)
                return loop_strata(k, gwrap(g), one_if(c), h, n, T)
            end
        end
        (; f, hand, x)
    end
end

# == Convolutions ==

function loop_convolve(k, x, g, S, T)
    D = nlag(k)
    y = zeros(eltype(k), S, T)
    @inbounds for t in 1:T
        for l in 0:(min(D, t) - 1)
            @simd for s in 1:S
                y[s, t] += kernel_at(k, s, l + 1) * x[s, t - l]
            end
        end
        @simd for s in 1:S
            y[s, t] *= at(g, s, t)
        end
    end
    return sum(y)
end
function loop_convolve(k, x::AbstractVector, g, S, T)
    D = length(k)
    s = zero(eltype(k))
    @inbounds for t in 1:T
        y = zero(eltype(k))
        @simd for l in 0:(min(D, t) - 1)
            y += k[l + 1] * x[t - l]
        end
        s += at(g, 1, t) * y
    end
    return s
end
for D in (1, 7, 30), S in (0, 1, 5, 50), kernel in ("shared", "per stratum"),
        gain in ("no", "number", "vector", "matrix")

    S == 0 && (kernel == "shared" && gain != "matrix" || continue)
    S > 0 && gain == "vector" && continue
    name = "Convolution: $kernel kernel of $D, $gain gain, " *
        (S == 0 ? "series" : "S = $S")
    case(name) do T
        n = max(S, 1)
        ks = kernel == "shared" ? (D,) : (n, D)
        xs = S == 0 ? (T,) : (n, T)
        gs = gain == "vector" ? (T,) : gain == "matrix" ? (n, T) : ()
        k0 = kernel == "shared" ? kernel_of(D) : kernels_of(n, D)
        x = [vec(k0); 1 .+ 0.1 .* sin.(1:prod(xs)); fill(0.9, prod(gs))]
        wrap = kernel == "shared" ? identity : PerStratum
        function f(θ)
            k, v, g = pieces(θ, ks, xs, gs)
            c = Convolution(wrap(k))
            return gain == "no" ? sum(c(v)) : sum(c(v; gain = g))
        end
        function hand(θ)
            k, v, g = pieces(θ, ks, xs, gs)
            return loop_convolve(k, v, gain == "no" ? 1.0 : g, n, T)
        end
        (; f, hand, x)
    end
end

# == Growth ==

# The rate of `g * sum(k[l] * exp(-r * l)) == 1` by Newton steps, with the
# last one taken on the parameters so that its derivative is the root's.
function newton_rate(k, g)
    r = 0.0
    for i in 1:50
        m = d = 0.0
        @inbounds @simd for l in eachindex(k)
            e = k[l] * exp(-r * l)
            m += e
            d += l * e
        end
        Δ = (g * m - 1) / (g * d)
        r += Δ
        abs(Δ) < 1.0e-10 && break
    end
    return r
end
for L in (5, 14), S in (1, 5, 50), kernel in ("shared", "per stratum"),
        gain in ("number", "per stratum"), coupling in ("none", "scaled", "dense")

    S == 1 && coupling == "dense" && continue
    coupling == "dense" && kernel == "per stratum" && S == 50 && continue
    name = "growth: $kernel kernel of $L, $gain gain, $coupling coupling, S = $S"
    case(name; ns = (1, 1)) do _
        ks = kernel == "shared" ? (L,) : (S, L)
        gs = gain == "number" ? () : (S,)
        k0 = kernel == "shared" ? kernel_of(L) : kernels_of(S, L)
        x = [vec(k0); 1.5 .+ 0.01 .* (1:prod(gs))]
        wrap = kernel == "shared" ? identity : PerStratum
        gwrap = gain == "number" ? identity : PerStratum
        C = coupling == "none" ? I : coupling == "scaled" ? 0.98I : mixing(S)
        λ = coupling == "scaled" ? 0.98 : 1.0
        f = θ -> begin
            k, g = pieces(θ, ks, gs)
            sum(CR.growth(Recurrence(wrap(k); coupling = C), gwrap(g)).rate)
        end
        value(θ) = begin
            k, g = pieces(θ, ks, gs)
            s = 0.0
            n = kernel == "shared" && gain == "number" ? 1 : S
            for j in 1:n
                kj = kernel_row(k, j)
                s += newton_rate(kj, λ * at(g, j, j))
            end
            return s
        end
        hand = coupling == "dense" ? nothing : value
        # The derivative at the root: dr = (dg * m + g * dm) / (g * d).
        function hand_grad!(ḡ, θ)
            k, g = pieces(θ, ks, gs)
            fill!(ḡ, 0)
            n = kernel == "shared" && gain == "number" ? 1 : S
            for j in 1:n
                kj = kernel_row(k, j)
                gj = λ * at(g, j, j)
                r = newton_rate(kj, gj)
                m = d = 0.0
                @inbounds for l in 1:L
                    e = kj[l] * exp(-r * l)
                    m += e
                    d += l * e
                end
                @inbounds for l in 1:L
                    i = kernel == "shared" ? l : j + (l - 1) * S
                    ḡ[i] += exp(-r * l) / d
                end
                ḡ[length(k) + (gain == "number" ? 1 : j)] += λ * m / (gj * d)
            end
            return ḡ
        end
        coupling == "dense" ? (; f, hand, x) : (; f, hand, x, hand_grad!)
    end
end
print_table()
