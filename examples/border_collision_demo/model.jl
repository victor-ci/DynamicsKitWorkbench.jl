"""
    border_collision_normal_form(; slope_left=0.4, slope_right=-0.4)

One-dimensional continuous piecewise-linear map in the canonical border-collision normal form

    x_{n+1} = a(x) · x_n + μ,   a(x) = slope_left  for x ≤ 0
                                       slope_right for x > 0

with the switching border at `x = 0`. The single fixed point crosses that border as the parameter
`μ` sweeps through zero; because both branch slopes lie inside the unit circle the fixed point
survives the crossing, so the collision at `μ ≈ 0` is a **generic persistence** border-collision
bifurcation (no companion cycle, no jump to chaos). It is deliberately the simplest system that
exercises the workbench's automatic BCB interpretation for `DiscreteMap` systems with switching
events.

Returns a `DiscreteMap` built from the public DynamicsKit API. `SVector` keeps the right-hand side
element-type generic so ForwardDiff can differentiate it during branch scanning.
"""
function border_collision_normal_form(; slope_left::Float64=0.4, slope_right::Float64=-0.4)
    f = function (x, p)
        a = x[1] > 0 ? slope_right : slope_left
        return SVector(a * x[1] + p[1])
    end
    border = SwitchingEvent("border", (x, p) -> x[1])
    return DiscreteMap(
        f, 1, [:mu], "Border-collision normal form";
        switching_events=[border],
    )
end
