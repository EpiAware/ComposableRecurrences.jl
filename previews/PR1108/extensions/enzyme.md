# Enzyme gradients

Loading Enzyme registers the [rule](/explanation/adjoints-and-backends#adjoint-routing) of every operator as an Enzyme reverse-mode rule, so Enzyme is one of the [backends](/explanation/adjoints-and-backends#adjoint-backends). Use reverse mode:

```julia
using ComposableRecurrences, Enzyme
using DifferentiationInterface: AutoEnzyme, gradient
backend = AutoEnzyme(;
    mode = Enzyme.Reverse, function_annotation = Enzyme.Const
)
r = Recurrence([0.5, 0.3])
loss(R) = sum(r(R; history = [1.0, 1.0]))
round.(gradient(loss, backend, fill(1.1, 4)); digits = 3)

# output

4-element Vector{Float64}:
 2.17
 1.615
 1.04
 0.613
```

`function_annotation = Enzyme.Const` says that the loss itself holds nothing to differentiate. Without it Enzyme raises an `EnzymeMutabilityException` for many losses that capture an array, such as one that calls an operator twice. Turing and Wren pass the data of a model separately, so models written in them do not need it.

The operators need no runtime activity, in reverse or forward mode, whichever of their arrays are fitted and whichever are constant. Leave it off where your own code allows, as it slows some forward gradients.

Code outside the operators can need it. A function of your own that takes or returns an operator with a constant array beside a fitted one is refused unless it is inlined, so mark it `@inline`. The same holds for one that returns a modifier or a coefficient made from data:

```julia
@inline pool(N) = Depletion(PerStratum(N))
```

Turning runtime activity on works too.

Enzyme's default mode also raises an `EnzymeRuntimeActivityError` for some losses that use a global array. The array is in a global that is not `const`, or the loss computes with a `const` one or wraps it, as `K .+ 0.05` and `Diagonal(d)` do. Pass the data to the loss as an argument, or turn runtime activity on.

Take care where a function given to `sum` reads data of floats, as `sum(t -> (d[t] - y[t])^2, eachindex(d))` does. On Julia 1.13 Enzyme's reverse mode crashes Julia when `d` is a `const` global there, even with runtime activity on. When `d` is an argument it raises an `EnzymeRuntimeActivityError`. Write the sum as a generator, which works in both cases:

```julia
sum((d[t] - y[t])^2 for t in eachindex(d))
```

Enzyme's forward mode can crash Julia, after many gradients, when the loss itself makes a constant array, as in `r(R; history = fill(5.0, 12))`. Make the array once, outside the loss, or use reverse mode.

Call [`convert_floats`](/lib/public#ComposableRecurrences.convert_floats) before the loss, not inside it. Julia cannot infer the type it returns, so most of Enzyme's modes stop with an error.

Enzyme gives a wrong gradient, with no error, for a value read from a task with `fetch`. Have each task write its result into an array instead, whose gradient is right, as it is for `Threads.@threads`.

Enzyme gives a wrong gradient, with no error, when the loss copies an array whose element type allows `missing` or `nothing`, as `copy(x)`, `x[1:end]` and `vcat(x, y)` do. It does so in both modes, even when no value is missing. Its forward mode does the same for a constant array of `Real` or `Any`, unless runtime activity is on. Convert the data with `Float64.(x)` outside the loss.

Enzyme's reverse mode also loses gradients, with no error, when an array of pairs such as change points is joined with `vcat` or grown with `push!` in the loss. Join the values, then build the pairs at once, as `Pair.(starts, vcat(a, b))`.

On Julia 1.13 Enzyme's reverse mode can crash Julia on a loss that calls a closure for each series of a tuple, as `sum(ntuple(k -> sum(w .* ys[k]), 3))` does. Sum over the series in a loop instead:

```julia
function loss(θ)
    ys = Convolution(θ)(xs)
    total = zero(eltype(θ))
    for k in eachindex(ys)
        total += sum(w .* ys[k])
    end
    return total
end
```

On Julia 1.12 Enzyme can crash Julia when gradients are taken on several threads at once, such as one for each chain of a fit. It happens when a function builds an array and passes it to another, as `MvNormal` does, so use Julia 1.13 or [Mooncake](/extensions/mooncake#extension-mooncake) for that.

Enzyme's place among the other backends is in [Backends](/explanation/adjoints-and-backends#adjoint-backends).

All extensions are listed in the [overview](/tutorials/index#extensions-overview).
