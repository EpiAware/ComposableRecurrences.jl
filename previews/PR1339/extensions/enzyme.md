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

Turn runtime activity on instead if that function also joins the parts of a run with `cat`, as inlining it can crash Julia. Enzyme's default mode also refuses some losses that read their data from globals that are not `const`, or that compute with a constant global array or wrap one, as `K .+ 0.05` and `Diagonal(d)` do. Pass the data to the loss as an argument, or build it inside the loss.

Enzyme's forward mode can give a wrong gradient when data in a global that is not `const` is passed by keyword. Put the code in a function that takes the data as arguments, or make the operator `const`:

```julia
r = Recurrence([0.5, 0.3])
imports = 0.4

wrong(R) = sum(r(R; history = [1.0, 1.0], add = imports))

right(R, r, imports) = sum(r(R; history = [1.0, 1.0], add = imports))
gradient(right, backend, R, Constant(r), Constant(imports))
```

A call with an array in place of the number `imports` raises an error. With a single number the gradient is wrong with no error, and runtime activity does not help. A function of your own that takes data by keyword has the same fault for arrays and numbers.

Enzyme forward mode can crash Julia when the loss itself makes a constant array and passes it on, as with `renewal(R, fill(5.0, 12), g)`. Make the array once, outside the loss, or use reverse mode.

Call [`convert_floats`](/lib/public#ComposableRecurrences.convert_floats) before the loss, not inside it. Julia cannot infer the type it returns, and Enzyme then stops with an `EnzymeNoShadowError`.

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

Taking gradients on several threads at once, such as one for each chain of a fit, needs Enzyme 0.13.228 or later, which the package asks for. Earlier versions can crash Julia or give wrong gradients with no error. On Julia 1.12 Enzyme can still crash there when a function builds an array and passes it to another, as `MvNormal` does, so use Julia 1.13 or [Mooncake](/extensions/mooncake#extension-mooncake) for that.

Enzyme's place among the other backends is in [Backends](/explanation/adjoints-and-backends#adjoint-backends).

All extensions are listed in the [overview](/tutorials/index#extensions-overview).
