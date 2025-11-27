using JuMP
using HiGHS
import MathOptInterface as MOI
using Random
using Plots
using Statistics

# -----------------------------
# GLOBALS & CONSTANTS
# -----------------------------
const K = 10^6
const epsilon = 1e-3

# Globals (populated in initialize_problem)
global M, J
global ST, PT, DD, w, Pfail, Cap, sequence_labels
global job_machine, completed_portions, downtime_windows
global S_val, C_val, x_val, assigned_machine_cached
global chains, model, objective_choice, time_imit
global iter

# -----------------------------
# Helper / small utilities
# -----------------------------
dur(i, j) = ST[i, j] + PT[i, j]

function random_matrix_with_K(rows, cols, minval, maxval; K=K, Kprob=0.1)
    [rand() < Kprob ? K : rand(minval:maxval) for _ in 1:rows, _ in 1:cols]
end

function chains_from_labels(labels::Vector{String})
    bylab = Dict{String, Vector{Int}}()
    for (idx, lab) in enumerate(labels)
        if !isempty(lab) && lab != "0"
            push!(get!(bylab, lab, Int[]), idx)
        end
    end
    [jobs for jobs in values(bylab) if length(jobs) >= 1]
end

function merge_windows!(windows::Vector{Tuple{Float64,Float64}})
    if isempty(windows)
        return windows
    end
    sort!(windows, by = x -> x[1])
    merged = Vector{Tuple{Float64,Float64}}()
    cur_s, cur_e = windows[1]
    for (s,e) in windows[2:end]
        if s <= cur_e + 1e-8
            cur_e = max(cur_e, e)
        else
            push!(merged, (cur_s, cur_e))
            cur_s, cur_e = s, e
        end
    end
    push!(merged, (cur_s, cur_e))
    empty!(windows)
    append!(windows, merged)
    return windows
end

# -------------------------------------------------------------------
# Universal helper: build combined schedule that includes:
# - previously saved completed portions (global),
# - completed & ongoing_nonfail jobs (unchanged),
# - completed portion of interrupted jobs (up to t_fail),
# - remaining/rescheduled parts (from model2 variables).
# -------------------------------------------------------------------
function build_combined_schedule(M, fixed_jobs, interrupted_on_fail, Jrem,
                                 assigned_machine_cached, S_val, C_val, t_fail,
                                 model2, x2, S2, C2)
    # Start from cumulative completed pieces saved across earlier failures
    combined_schedule2 = Dict(i => copy(completed_portions[i]) for i in M)

    # 1) Completed and ongoing (non-failed) jobs
    for j in fixed_jobs
        am = assigned_machine_cached[j]
        if !isnothing(am)
            push!(combined_schedule2[am], (j, S_val[j], C_val[j]))
        end
    end

    # 2) Completed portion of interrupted jobs (pre-failure)
    for j in interrupted_on_fail
        am = assigned_machine_cached[j]
        if am !== nothing
            s_completed = S_val[j]
            c_completed = min(C_val[j], t_fail)
            if c_completed > s_completed
                push!(combined_schedule2[am], (j, s_completed, c_completed))
            end
        end
    end

    # 3) Remaining/rescheduled parts (from the reduced model) - only if model has values
    if JuMP.has_values(model2)
        for j in Jrem
            am = findfirst(i -> value(x2[i,j]) > 0.5, M)
            if !isnothing(am)
                push!(combined_schedule2[am], (j, value(S2[j]), value(C2[j])))
            end
        end
    end

    # sort each machine's jobs by start time
    for i in M
        combined_schedule2[i] = sort(combined_schedule2[i], by = x -> x[2])
    end

    return combined_schedule2
end

# -----------------------------
# Initialization
# -----------------------------
function initialize_problem(; objective_choice_in=1, num_machines=5, num_jobs=30, time_limit=20, rng_seed=123)
    global M, J, ST, PT, DD, w, Pfail, Cap, sequence_labels
    global downtime_windows, completed_portions, job_machine
    global chains, objective_choice, time_imit, iter
    global x_val, S_val, C_val, assigned_machine_cached

    objective_choice = objective_choice_in
    time_imit = time_limit

    M = 1:num_machines
    J = 1:num_jobs

    ST_min, ST_max = 1, 3
    PT_min, PT_max = 3, 7

    Random.seed!(rng_seed)
    Kprob = 0.1
    ST = random_matrix_with_K(num_machines, num_jobs, ST_min, ST_max, Kprob=Kprob)
    PT = random_matrix_with_K(num_machines, num_jobs, PT_min, PT_max, Kprob=Kprob)
    for row in eachrow(ST .+ PT)
        formatted_row = [val > 1000000 ? "K" : string(val) for val in row]
        println(join(formatted_row, " "))
    end

    DD = [rand(0:8) for _ in J]
    w  = [rand(1:10) for _ in J]
    Pfail = [rand(0.02:0.01:0.08) for _ in M, _ in J]
    Cap = [rand(num_jobs/2:num_jobs) for _ in M]
    labels_pool = ["", "", "", "", "", "A", "B", "C"]
    sequence_labels = [rand(labels_pool) for _ in J]
    chains = chains_from_labels(sequence_labels)
    println("Chains identified: ", chains)

    downtime_windows = Dict(i => Vector{Tuple{Float64,Float64}}() for i in M)
    completed_portions = Dict(i => Vector{Tuple{Int,Float64,Float64}}() for i in M)
    job_machine = Dict{Int, Int}()

    # placeholders that will be set on solve
    x_val = Dict{Tuple{Int,Int}, Float64}()
    S_val = Dict{Int, Float64}()
    C_val = Dict{Int, Float64}()
    assigned_machine_cached = Dict{Int, Union{Int,Nothing}}()

    iter = 1

    println("✅ Problem initialized with $num_machines machines and $num_jobs jobs.")
    return nothing
end

# -----------------------------
# Build initial model and solve
# -----------------------------
function solve_initial_model()
    global x_val, S_val, C_val, assigned_machine_cached, job_machine, model

    model = Model(HiGHS.Optimizer)
    MOI.set(model, MOI.TimeLimitSec(), time_imit)

    @variable(model, x[M, J], binary = true)
    @variable(model, y[j1 in J, j2 in J, i in M; j1 < j2], binary = true)
    @variable(model, S[J] >= 0)
    @variable(model, C[J] >= 0)
    @variable(model, T[J] >= 0)
    @variable(model, E[J] >= 0)

    @constraint(model, [j in J], sum(x[i,j] for i in M) == 1)
    @constraint(model, [j in J], C[j] == S[j] + sum(dur(i,j)*x[i,j] for i in M))
    @constraint(model, [i in M], sum(x[i,j] for j in J) <= Cap[i])

    job_best_dur = [minimum(dur(i,j) for i in M) for j in J]
    H = sum(job_best_dur)
    bigM = 1000

    for i in M, j1 in J, j2 in J
        if j1 < j2
            @constraint(model, S[j2] >= C[j1] - bigM*(1 - y[j1,j2,i]) - bigM*(2 - x[i,j1] - x[i,j2]))
            @constraint(model, S[j1] >= C[j2] - bigM*(y[j1,j2,i]) - bigM*(2 - x[i,j1] - x[i,j2]))
            @constraint(model, y[j1,j2,i] <= x[i,j1])
            @constraint(model, y[j1,j2,i] <= x[i,j2])
            @constraint(model, y[j1,j2,i] >= x[i,j1] + x[i,j2] - 1)
        end
    end

    @constraint(model, [j in J], T[j] >= C[j] - DD[j])
    @constraint(model, [j in J], E[j] >= DD[j] - C[j])
    
    for chain in chains
        for k in 2:lastindex(chain)
            jprev = chain[k-1]; jcurr = chain[k]
            for i in M
                @constraint(model, x[i,jcurr] - x[i,jprev] == 0)
            end
            @constraint(model, S[jcurr] >= C[jprev])
        end
    end

    @expression(model, total_failure, sum(Pfail[i, j]*x[i,j] for i in M, j in J))

    if objective_choice == 1
        @objective(model, Min, sum(w[j]*T[j] for j in J) + epsilon*total_failure)
    elseif objective_choice == 2
        @variable(model, Cmax >= 0)
        @constraint(model, [j in J], Cmax >= C[j])
        @objective(model, Min, sum(w[j]*Cmax for j in J) + epsilon*total_failure)
    else
        @objective(model, Min, sum(w[j]*(E[j]+T[j]) for j in J) + epsilon*total_failure)
    end

    optimize!(model)
    if !JuMP.has_values(model)
        println("\n--- Initial results: no primal solution available (solver returned no values). ---")
        println("Termination status: ", termination_status(model))
        println("Objective (dual bound): ", try
            objective_value(model)
        catch
            "n/a"
        end)
        x_val = Dict{Tuple{Int,Int}, Float64}()
        S_val = Dict{Int, Float64}()
        C_val = Dict{Int, Float64}()
        assigned_machine_cached = Dict{Int, Union{Int,Nothing}}()
        job_machine = Dict{Int, Int}()
        return model
    end

    try
        x_val = Dict((i,j) => value(x[i,j]) for i in M, j in J)
        S_val = Dict(j => value(S[j]) for j in J)
        C_val = Dict(j => value(C[j]) for j in J)
    catch e
        println("⚠️ Warning: error while reading variable values: ", e)
        x_val = Dict{Tuple{Int,Int}, Float64}()
        S_val = Dict{Int, Float64}()
        C_val = Dict{Int, Float64}()
    end

    assigned_machine_cached = Dict{Int, Union{Int,Nothing}}()
    for j in J
        am = findfirst(i -> get(x_val, (i,j), 0.0) > 0.5, M)
        assigned_machine_cached[j] = isnothing(am) ? nothing : am
        if !isnothing(am)
            job_machine[j] = am
        end
    end

    println("\n--- Initial results (cached) ---")
    println("Termination status: ", termination_status(model))
    println("Objective value: ", try
        objective_value(model)
    catch
        "n/a"
    end)
    return model
end


# -----------------------------
# Plotting helpers
# -----------------------------
function plot_gantt_combined(combined_schedule, downtime_windows::Dict{Int, Vector{Tuple{Float64,Float64}}})
    colors = palette(:tab10)

    plt = plot(; 
        xlabel="Time", 
        ylabel="Machines", 
        title="Gantt Chart", 
        legend=false,
        yticks=(collect(M), ["Machine $i" for i in M]),
        size=(1000,400),
        left_margin=10Plots.mm,     
        bottom_margin=10Plots.mm, 
        top_margin=5Plots.mm,
        right_margin=5Plots.mm,
    )

    max_time = 0.0
    for (i, jobs) in combined_schedule
        for (j, s, c) in jobs
            if s < c
                x_rect = [s, c, c, s, s]
                y_rect = [i-0.4, i-0.4, i+0.4, i+0.4, i-0.4]
                plot!(plt, x_rect, y_rect, seriestype=:shape,
                      color=colors[(j % length(colors)) + 1], alpha=0.85, label="")
                annotate!(plt, (s + (c-s)/2, i, text("Job $j", :white, :center, 8)))
                max_time = max(max_time, c)
            end
        end
    end

    for i in keys(downtime_windows)
        for (dstart, dend) in downtime_windows[i]
            x_rect = [dstart, dend, dend, dstart, dstart]
            y_rect = [i-0.4, i-0.4, i+0.4, i+0.4, i-0.4]
            plot!(plt, x_rect, y_rect, seriestype=:shape, color=:gray, alpha=0.4, label="")
            annotate!(plt, (dstart + (dend-dstart)/2, i, text("DOWN", :black, :center, 8)))
            max_time = max(max_time, dend)
        end
    end
    plot!(plt, xlim=(0, max_time * 1.25)) 

    return plt
end



function save_initial_gantt(fname::AbstractString="gantt_chart.png")
    combined_schedule = Dict(i => [] for i in M)
    for j in J
        am = assigned_machine_cached[j]
        if !isnothing(am)
            push!(combined_schedule[am], (j, S_val[j], C_val[j]))
        end
    end
    for i in M
        combined_schedule[i] = sort(combined_schedule[i], by = x -> x[2])
    end

    plt = plot_gantt_combined(combined_schedule, downtime_windows)
    savefig(plt, fname)
    println("\n📈 Initial Gantt chart saved as $(fname)")
end

# -----------------------------
# Failure simulation function (callable)
# -----------------------------
function simulate_failure!(m_fail::Int, t_fail::Float64, TTR_new::Float64)
    global model, assigned_machine_cached, S_val, C_val, x_val, job_machine, completed_portions, downtime_windows, iter

    println("\n--- Simulating failure: Machine = $m_fail, t_fail = $t_fail, TTR = $TTR_new ---")
    push!(downtime_windows[m_fail], (t_fail, t_fail + TTR_new))
    merge_windows!(downtime_windows[m_fail])

    completed_jobs = [j for j in J if C_val[j] <= t_fail]
    in_progress = [j for j in J if S_val[j] <= t_fail < C_val[j]]
    ongoing_nonfail = [j for j in in_progress if assigned_machine_cached[j] != m_fail]
    interrupted_on_fail = [j for j in in_progress if assigned_machine_cached[j] == m_fail]
    fixed_jobs = union(completed_jobs, ongoing_nonfail)
    remaining_jobs = setdiff(collect(J), fixed_jobs)

    println("Completed jobs before failure: ", completed_jobs)
    println("Ongoing jobs at failure time (not on failed machine): ", ongoing_nonfail)
    println("Interrupted jobs on failed machine: ", interrupted_on_fail)
    println("Remaining jobs to reschedule: ", remaining_jobs)

    if isempty(remaining_jobs)
        println("No remaining jobs to reschedule. Nothing to do.")
        return nothing
    end

    for j in interrupted_on_fail
        am = assigned_machine_cached[j]
        if am !== nothing
            s_completed = S_val[j]
            c_completed = min(C_val[j], t_fail)
            if c_completed > s_completed
                push!(completed_portions[am], (j, s_completed, c_completed))
            end
        end
    end

    # -----------------------------
    # Build model2 for remaining jobs
    # -----------------------------
    model2 = Model(HiGHS.Optimizer)
    MOI.set(model2, MOI.TimeLimitSec(), time_imit)

    Jrem = sort(remaining_jobs)
    @variable(model2, x2[i in M, j in Jrem], binary = true)
    @variable(model2, y2[j1 in Jrem, j2 in Jrem, i in M; j1 < j2], binary = true)
    @variable(model2, S2[j in Jrem] >= 0)
    @variable(model2, C2[j in Jrem] >= 0)
    @variable(model2, T2[j in Jrem] >= 0)
    @variable(model2, E2[j in Jrem] >= 0)
    for j in Jrem
        if haskey(job_machine, j)
            fixed_m = job_machine[j]
            for i in M
                if i == fixed_m
                    @constraint(model2, x2[i, j] == 1)
                else
                    @constraint(model2, x2[i, j] == 0)
                end
            end
        end
    end

    @constraint(model2, [j in Jrem], sum(x2[i,j] for i in M) == 1)
    @constraint(model2, [i in M], sum(x2[i,j] for j in Jrem) <= Cap[i])

    job_best_dur_rem = [minimum(dur(i,j) for i in M) for j in Jrem]
    H2 = sum(job_best_dur_rem)
    bigM2 = 1000

    for i in M, j1 in Jrem, j2 in Jrem
        if j1 < j2
            @constraint(model2, S2[j2] >= C2[j1] - bigM2*(1 - y2[j1,j2,i]) - bigM2*(2 - x2[i,j1] - x2[i,j2]))
            @constraint(model2, S2[j1] >= C2[j2] - bigM2*(y2[j1,j2,i]) - bigM2*(2 - x2[i,j1] - x2[i,j2]))
            @constraint(model2, y2[j1,j2,i] <= x2[i,j1])
            @constraint(model2, y2[j1,j2,i] <= x2[i,j2])
            @constraint(model2, y2[j1,j2,i] >= x2[i,j1] + x2[i,j2] - 1)
        end
    end

    @constraint(model2, [j in Jrem], T2[j] >= C2[j] - DD[j])
    @constraint(model2, [j in Jrem], E2[j] >= DD[j] - C2[j])
    for chain in chains
        for k in 2:lastindex(chain)
            jprev = chain[k-1]; jcurr = chain[k]
            if (jprev in Jrem) && (jcurr in Jrem)
                for i in M
                    @constraint(model2, x2[i,jcurr] - x2[i,jprev] == 0)
                end
                @constraint(model2, S2[jcurr] >= C2[jprev])
            elseif (jprev in completed_jobs) && (jcurr in Jrem)
                @constraint(model2, S2[jcurr] >= C_val[jprev])
            elseif (jprev in Jrem) && (jcurr in completed_jobs)
                nothing
            end
        end
    end

    zwin = Dict{Tuple{Int,Int,Int}, VariableRef}()
    for i in M
        windows = downtime_windows[i]
        for (widx, (ws, we)) in enumerate(windows)
            for j in Jrem
                zname = Symbol("zwin_$(i)_$(widx)_$(j)")
                zwin[(i,widx,j)] = @variable(model2, base_name=string(zname), binary = true)
                @constraint(model2, S2[j] >= we * zwin[(i,widx,j)] - bigM2*(1 - x2[i,j]))
                @constraint(model2, C2[j] <= ws + bigM2*zwin[(i,widx,j)] + bigM2*(1 - x2[i,j]))
            end
        end
    end

    @constraint(model2, [j in Jrem], S2[j] >= t_fail)
    last_completion = Dict(i => 0.0 for i in M)
    for i in M
        vals = [C_val[j] for j in fixed_jobs if assigned_machine_cached[j] == i]
        last_completion[i] = isempty(vals) ? 0.0 : maximum(vals)
    end
    for i in M, j in Jrem
        @constraint(model2, S2[j] >= last_completion[i] * x2[i,j])
    end

    remaining_dur_map = Dict{Int, Float64}()
    completed_dur_map = Dict{Int, Float64}()
    for j in interrupted_on_fail
        am = assigned_machine_cached[j]
        if am === nothing
            continue
        end
        processed = max(0.0, t_fail - S_val[j])
        orig = float(dur(am, j))
        rem = max(1e-6, orig - processed)
        remaining_dur_map[j] = rem
        completed_dur_map[j] = processed
    end

    for j in keys(completed_dur_map)
        println("Job $j: Completed Duration=", completed_dur_map[j], ", Remaining Duration=", remaining_dur_map[j])
    end
    @constraint(model2, [j in Jrem],
        C2[j] == S2[j] + sum(
            ((haskey(remaining_dur_map, j) && i == m_fail) ? remaining_dur_map[j] : float(dur(i,j))) * x2[i,j]
            for i in M)
    )

    if objective_choice == 1
        @objective(model2, Min, sum(w[j]*T2[j] for j in Jrem) + epsilon*sum(Pfail[i,j]*x2[i,j] for i in M, j in Jrem))
    elseif objective_choice == 2
        @variable(model2, Cmax2 >= 0)
        @constraint(model2, [j in Jrem], Cmax2 >= C2[j])
        @objective(model2, Min, sum(w[j]*Cmax2 for j in Jrem) + epsilon*sum(Pfail[i,j]*x2[i,j] for i in M, j in Jrem))
    else
        @objective(model2, Min, sum(w[j]*(E2[j]+T2[j]) for j in Jrem) + epsilon*sum(Pfail[i,j]*x2[i,j] for i in M, j in Jrem))
    end

    optimize!(model2) 
    combined_schedule2 = build_combined_schedule(M, fixed_jobs, interrupted_on_fail, Jrem,
                                                assigned_machine_cached, S_val, C_val, t_fail,
                                                model2, x2, S2, C2)

    if JuMP.has_values(model2)
        for j in Jrem
            am = findfirst(i -> value(x2[i,j]) > 0.5, M)
            if !isnothing(am)
                S_val[j] = value(S2[j])
                C_val[j] = value(C2[j])
                assigned_machine_cached[j] = am
                for i in M
                    x_val[(i,j)] = (i == am) ? 1.0 : 0.0
                end
                if !haskey(job_machine, j)
                    job_machine[j] = am
                end
            end
        end
    else
        println("Warning: reduced model had no values after solve.")
    end

    plt_updated = plot_gantt_combined(combined_schedule2, downtime_windows)
    fname = "updated_gantt_chart_$(iter).png"
    savefig(plt_updated, fname)
    println("\n📈 Updated Gantt chart saved as $(fname)")

    iter += 1
    return combined_schedule2
end

# -----------------------------
# Example run
# -----------------------------
function main_demo()
    # 1) initialize with defaults (you can tweak objective_choice_in, num_machines, num_jobs, etc.)
    initialize_problem(objective_choice_in=1, num_machines=5, num_jobs=30, time_limit=20,rng_seed=0)

    # 2) solve initial model
    solve_initial_model()

    # 3) save initial gantt
    save_initial_gantt(joinpath(@__DIR__, "..", "assets", "gantt_chart.png"))


    # 4) Example failure simulations (call simulate_failure! as desired)
    try
        simulate_failure!(2, 10.0, 4.0)   # machine 2 fails at t=10, repair time=4
    catch e
        println("Error during simulate_failure!(): ", e)
    end

    try
        simulate_failure!(3, 18.0, 3.0)   # machine 3 fails at t=18, repair time=3
    catch e
        println("Error during simulate_failure!(): ", e)
    end

    println("\n✅ Demo complete. Check generated PNG files (gantt_chart.png, updated_gantt_chart_1.png, ...).")
end

if abspath(PROGRAM_FILE) == @__FILE__
    main_demo()
end
