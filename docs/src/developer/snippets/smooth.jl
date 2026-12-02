struct Smooth{A}
    a::A
end
CR.init(::Smooth, θ, history) = last(history)
function CR.step(::Smooth, θ, v, s)
    s′ = θ.a * s + (1 - θ.a) * v
    return s′, s′
end
