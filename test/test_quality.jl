@testset "Package quality" begin
    # `persistent_tasks` re-precompiles the package in a subprocess (minutes of redundant work + a CI
    # timeout risk); the workbench starts its HTTP server only via an explicit `launch_workbench` call,
    # never at load, so the check adds cost without value here.
    Aqua.test_all(DynamicsKitWorkbench; ambiguities=false, persistent_tasks=false)
end
