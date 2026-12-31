# FFT convolutions

Loading FFTW lets a [`Convolution`](/lib/public#ComposableRecurrences.Convolution) built with `method = FFTMethod()` run its lag sum by a fast Fourier transform ([`FFTMethod`](/lib/public#ComposableRecurrences.FFTMethod)). It covers a fixed kernel on `Float32` or `Float64` arrays, and each output matches the direct method to a relative `1e-6`, or `1e-4` in `Float32`. The transform is worth asking for with a long kernel, of hundreds of lags, over a long series.

Here a delay of 400 lags smooths a noisy series of 2000 values.

```julia
using ComposableRecurrences, FFTW
using ComposableRecurrences: FFTMethod
using CairoMakie, Random

kernel = exp.(-(0:399) ./ 50) ./ 50
x = 2 .+ sin.((1:2000) ./ 200) .+ randn(Xoshiro(1), 2000)
smooth = Convolution(kernel; method = FFTMethod())(x)

fig = Figure(size = (640, 300))
ax = Axis(fig[1, 1]; xlabel = "Time", ylabel = "Value")
lines!(ax, x; color = (:grey, 0.4), label = "Input")
lines!(ax, smooth; linewidth = 2, label = "Convolution")
axislegend(ax)
fig
```

![](bivvcgu.png){width=640px height=300px}

The reverse pass runs inside the package's own rule, so no AD backend needs FFT rules.
