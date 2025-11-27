# run.jl — Entry point for the Scheduler GUI

cd(@__DIR__)  # ensure paths resolve correctly

include("src/backend.jl")
include("src/frontend.jl")

println("Scheduler GUI loaded. Running application...")
