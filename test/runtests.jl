using Test
using DynamicsKitWorkbench
using DynamicsKit
using Aqua
using StaticArrays
using JSON3
using JLD2
using LinearAlgebra

include("support/fixtures.jl")
using .TestFixtures

const ALL_TEST_FILES = [
    "test_quality.jl",
    "test_workbench_catalog.jl",
    "test_workbench_cache.jl",
    "test_workbench_preview.jl",
    "test_workbench_sessions.jl",
    "test_workbench_requests.jl",
    "test_workbench_runner.jl",
    "test_workbench_chaos_design.jl",
    "test_workbench_bcb.jl",
    "test_workbench_derived.jl",
    "test_workbench_lyapunov_field.jl",
]

const TEST_TARGETS = Dict(
    "quality" => ["test_quality.jl"],
    "workbench" => [
        "test_workbench_catalog.jl",
        "test_workbench_cache.jl",
        "test_workbench_preview.jl",
        "test_workbench_sessions.jl",
        "test_workbench_requests.jl",
        "test_workbench_runner.jl",
        "test_workbench_chaos_design.jl",
        "test_workbench_adaptive.jl",
        "test_workbench_bcb.jl",
        "test_workbench_derived.jl",
        "test_workbench_lyapunov_field.jl",
    ],
    "workbench-catalog" => ["test_workbench_catalog.jl"],
    "workbench_catalog" => ["test_workbench_catalog.jl"],
    "workbench-schema" => ["test_workbench_catalog.jl"],
    "workbench_schema" => ["test_workbench_catalog.jl"],
    "workbench-cache" => ["test_workbench_cache.jl"],
    "workbench_cache" => ["test_workbench_cache.jl"],
    "workbench-preview" => ["test_workbench_preview.jl"],
    "workbench_preview" => ["test_workbench_preview.jl"],
    "workbench-sessions" => ["test_workbench_sessions.jl"],
    "workbench_sessions" => ["test_workbench_sessions.jl"],
    "workbench-requests" => ["test_workbench_requests.jl"],
    "workbench_requests" => ["test_workbench_requests.jl"],
    "workbench-runner" => ["test_workbench_runner.jl"],
    "workbench_runner" => ["test_workbench_runner.jl"],
    "workbench-chaos-design" => ["test_workbench_chaos_design.jl"],
    "workbench_chaos_design" => ["test_workbench_chaos_design.jl"],
    "workbench-adaptive" => ["test_workbench_adaptive.jl"],
    "workbench_adaptive" => ["test_workbench_adaptive.jl"],
    "workbench-bcb" => ["test_workbench_bcb.jl"],
    "workbench_bcb" => ["test_workbench_bcb.jl"],
    "workbench-derived" => ["test_workbench_derived.jl"],
    "workbench_derived" => ["test_workbench_derived.jl"],
    "workbench-lyapunov-field" => ["test_workbench_lyapunov_field.jl"],
    "workbench_lyapunov_field" => ["test_workbench_lyapunov_field.jl"],
    "workbench-slow" => ["test_workbench_slow.jl"],
    "workbench_slow" => ["test_workbench_slow.jl"],
)

function _selected_test_files(args)
    isempty(args) && return copy(ALL_TEST_FILES)
    selected = String[]
    for arg in args
        if arg in ("all", "full")
            return copy(ALL_TEST_FILES)
        end
        key = lowercase(String(arg))
        if !haskey(TEST_TARGETS, key)
            valid = join(sort(collect(keys(TEST_TARGETS))), ", ")
            error("Unknown test target '$arg'. Valid targets: $valid")
        end
        append!(selected, TEST_TARGETS[key])
    end
    return unique!(selected)
end

try
    @testset "DynamicsKitWorkbench" begin
        for file in _selected_test_files(ARGS)
            include(file)
        end
    end
finally
    DynamicsKitWorkbench._wait_for_cache_writes_under(DynamicsKitWorkbench._workbench_var_dir(); timeout_s=120.0)
end
