@testset "Package quality" begin
    Aqua.test_all(DynamicsKitWorkbench; ambiguities=false)
end
