using Gtk
using Dates
include("backend.jl")

function update_image(img::GtkImage, filename::String)
    if isfile(filename)
        set_gtk_property!(img, :file, filename)
    else
        println("⚠️ Image not found: $filename")
    end
end

win = GtkWindow("Scheduling GUI", 1100, 850)
main_box = GtkBox(:v, spacing=10)
for (k,v) in [(:margin_top,10),(:margin_bottom,5),(:margin_start,10),(:margin_end,10)]
    set_gtk_property!(main_box, k, v)
end
push!(win, main_box)

frame_init = GtkFrame("Initialization")
set_gtk_property!(frame_init, :margin_bottom, 5)
box_init = GtkBox(:h, spacing=5)
push!(frame_init, box_init)
push!(main_box, frame_init)

label_obj = GtkLabel("Objective (1=Tardiness, 2=Makespan, 3=E+T):")
entry_obj = GtkEntry(); set_gtk_property!(entry_obj, :text, "1")
set_gtk_property!(entry_obj, :tooltip_text, "1=Tardiness, 2=Makespan, 3=Earliness+Tardiness")

label_mach = GtkLabel("Machines:")
entry_mach = GtkEntry(); set_gtk_property!(entry_mach, :text, "5")

label_jobs = GtkLabel("Jobs:")
entry_jobs = GtkEntry(); set_gtk_property!(entry_jobs, :text, "30")

label_time = GtkLabel("Time limit:")
entry_time = GtkEntry(); set_gtk_property!(entry_time, :text, "20")

btn_init = GtkButton("Initialize & Solve")

push!(box_init, label_obj, entry_obj,
      label_mach, entry_mach,
      label_jobs, entry_jobs,
      label_time, entry_time,
      btn_init)

frame_fail = GtkFrame("Failure Simulation")
set_gtk_property!(frame_fail, :margin_bottom, 5)
box_fail = GtkBox(:h, spacing=5)
push!(frame_fail, box_fail)
push!(main_box, frame_fail)

label_mfail = GtkLabel("Machine fail #:")
entry_mfail = GtkEntry(); set_gtk_property!(entry_mfail, :text, "2")

label_tfail = GtkLabel("Failure time:")
entry_tfail = GtkEntry(); set_gtk_property!(entry_tfail, :text, "10")

label_ttr = GtkLabel("Repair time (TTR):")
entry_ttr = GtkEntry(); set_gtk_property!(entry_ttr, :text, "4")

btn_sim = GtkButton("Simulate Failure")
btn_clear = GtkButton("🧹 Clear Logs")

push!(box_fail, label_mfail, entry_mfail,
      label_tfail, entry_tfail,
      label_ttr, entry_ttr,
      btn_sim, btn_clear)

frame_plot = GtkFrame("Gantt Chart")
set_gtk_property!(frame_plot, :margin_bottom, 5)
box_plot = GtkBox(:v)
push!(frame_plot, box_plot)
push!(main_box, frame_plot)

img = GtkImage()
set_gtk_property!(img, :hexpand, true)
set_gtk_property!(img, :vexpand, false)
push!(box_plot, img)

frame_tables = GtkFrame("Data Tables (Read-Only)")
set_gtk_property!(frame_tables, :margin_bottom, 5)

notebook = GtkNotebook()

page_ST = GtkBox(:v)
page_PT = GtkBox(:v)
page_Cap = GtkBox(:v)
page_DD = GtkBox(:v)
page_w = GtkBox(:v)
page_Pfail = GtkBox(:v)
page_chains = GtkBox(:v)

push!(notebook, page_ST, GtkLabel("Setup Times"))
push!(notebook, page_PT, GtkLabel("Processing Times"))
push!(notebook, page_Cap, GtkLabel("Capacities"))
push!(notebook, page_DD, GtkLabel("Due Dates"))
push!(notebook, page_w, GtkLabel("Weights"))
push!(notebook, page_Pfail, GtkLabel("Failure Prob"))
push!(notebook, page_chains, GtkLabel("Chains"))

push!(frame_tables, notebook)
push!(main_box, frame_tables)

function matrix_to_text(matrix::AbstractMatrix)
    rows, cols = size(matrix)
    col_labels = ["J$(j)" for j in 1:cols]
    row_labels = ["M$(i)" for i in 1:rows]

    format_val(val) = val >= 1000000 ? "Infeasible" : string(val)

    col_widths = [maximum([length(format_val(matrix[i,j])) for i in 1:rows]; init=length(col_labels[j])) for j in 1:cols]
    rowlab_w = maximum(length.(row_labels))

    header_parts = [rpad("", rowlab_w)]
    for j in 1:cols
        push!(header_parts, rpad(col_labels[j], col_widths[j]+1))
    end
    lines = [join(header_parts, "  ")]

    for i in 1:rows
        parts = [rpad(row_labels[i], rowlab_w)]
        for j in 1:cols
            push!(parts, rpad(format_val(matrix[i,j]), col_widths[j]+1))
        end
        push!(lines, join(parts, "  "))
    end

    return join(lines, "\n")
end

function vector_to_text(vec::AbstractVector, row_label::String="")
    if isempty(vec)
        return "Empty"
    end
    col_labels = ["J$(j)" for j in 1:length(vec)]
    format_val(val) = val >= 1000000 ? "Infeasible" : string(val)
    col_widths = [max(length(format_val(vec[j])), length(col_labels[j])) for j in 1:length(vec)]
    rowlab_w = length(row_label)

    header_parts = [rpad("", rowlab_w)]
    for j in 1:length(vec)
        push!(header_parts, rpad(col_labels[j], col_widths[j]+1))
    end
    lines = [join(header_parts, "  ")]

    parts = [rpad(row_label, rowlab_w)]
    for j in 1:length(vec)
        push!(parts, rpad(format_val(vec[j]), col_widths[j]+1))
    end
    push!(lines, join(parts, "  "))

    return join(lines, "\n")
end

function vector_to_text_column(vec::AbstractVector, row_label_prefix::String="M")
    if isempty(vec)
        return "Empty"
    end
    row_labels = ["$(row_label_prefix)$(i)" for i in 1:length(vec)]
    format_val(val) = val >= 1000000 ? "Infeasible" : string(val)
    col_header = "Capacity"
    col_width = max(length(col_header), maximum([length(format_val(vec[i])) for i in 1:length(vec)]))
    rowlab_w = maximum(length.(row_labels))

    header_parts = [rpad("", rowlab_w), rpad(col_header, col_width+1)]
    lines = [join(header_parts, "  ")]

    for i in 1:length(vec)
        parts = [rpad(row_labels[i], rowlab_w), rpad(format_val(vec[i]), col_width+1)]
        push!(lines, join(parts, "  "))
    end

    return join(lines, "\n")
end

function chains_to_text(chains::Vector{Vector{Int}})
    if isempty(chains)
        return "No chains defined"
    end
    lines = String[]
    for (idx, chain) in enumerate(chains)
        chain_str = "Chain $idx: " * join(["J$j" for j in chain], " → ")
        push!(lines, chain_str)
    end
    return join(lines, "\n")
end

function matrix_to_textview(matrix::AbstractMatrix, title::String="")
    content = matrix_to_text(matrix)
    tv = GtkTextView()
    set_gtk_property!(tv, :editable, false)
    try
        set_gtk_property!(tv, :wrap_mode, 0)
    catch
    end
    try
        set_gtk_property!(tv, :monospace, true)
    catch
    end

    buf = GtkTextBuffer()
    set_gtk_property!(tv, :buffer, buf)
    set_gtk_property!(buf, :text, content)

    scrolled = GtkScrolledWindow()
    set_gtk_property!(scrolled, :vexpand, true)
    set_gtk_property!(scrolled, :hexpand, true)
    try
        set_gtk_property!(scrolled, :hscrollbar_policy, 1)
        set_gtk_property!(scrolled, :vscrollbar_policy, 1)
    catch
    end
    push!(scrolled, tv)
    return scrolled
end

function vector_to_textview(vec::AbstractVector, title::String="")
    content = vector_to_text(vec, "")
    return text_to_textview(content)
end

function vector_to_textview_column(vec::AbstractVector, row_label_prefix::String="M", title::String="")
    content = vector_to_text_column(vec, row_label_prefix)
    return text_to_textview(content)
end

function chains_to_textview(chains::Vector{Vector{Int}}, title::String="")
    content = chains_to_text(chains)
    return text_to_textview(content)
end

function text_to_textview(content::String)
    tv = GtkTextView()
    set_gtk_property!(tv, :editable, false)
    try
        set_gtk_property!(tv, :wrap_mode, 2)
    catch
    end
    try
        set_gtk_property!(tv, :monospace, true)
    catch
    end

    buf = GtkTextBuffer()
    set_gtk_property!(tv, :buffer, buf)
    set_gtk_property!(buf, :text, content)

    scrolled = GtkScrolledWindow()
    set_gtk_property!(scrolled, :vexpand, true)
    set_gtk_property!(scrolled, :hexpand, true)
    try
        set_gtk_property!(scrolled, :hscrollbar_policy, 1)
        set_gtk_property!(scrolled, :vscrollbar_policy, 1)
    catch
    end
    push!(scrolled, tv)
    return scrolled
end

status_label = GtkLabel("🟢 Ready")
push!(main_box, status_label)

status_frame = GtkFrame("Logs / Status")
status_view = GtkTextView()
set_gtk_property!(status_view, :editable, false)
set_gtk_property!(status_view, :wrap_mode, 2)
status_buffer = GtkTextBuffer()
set_gtk_property!(status_view, :buffer, status_buffer)
scrolled_logs = GtkScrolledWindow()
push!(scrolled_logs, status_view)
set_gtk_property!(scrolled_logs, :vexpand, true)
set_gtk_property!(scrolled_logs, :hexpand, true)
push!(status_frame, scrolled_logs)
push!(main_box, status_frame)

function log_message(msg::String)
    t = Dates.format(Dates.now(), "HH:MM:SS")
    old_text = get_gtk_property(status_buffer, :text, String)
    new_text = old_text * "[$t] $msg\n"
    set_gtk_property!(status_buffer, :text, new_text)
end

function parse_int(entry::GtkEntry, name::String)
    txt = strip(get_gtk_property(entry, :text, String))
    val = tryparse(Int, txt)
    if isnothing(val)
        log_message("⚠️ Invalid value for $name. Please enter an integer.")
        error("Invalid $name")
    end
    return val
end

function parse_float(entry::GtkEntry, name::String)
    txt = strip(get_gtk_property(entry, :text, String))
    val = tryparse(Float64, txt)
    if isnothing(val)
        log_message("⚠️ Invalid value for $name. Please enter a number.")
        error("Invalid $name")
    end
    return val
end

signal_connect(btn_init, "clicked") do _
    try
        set_gtk_property!(status_label, :label, "⚙️ Solving...")
        obj_choice = parse_int(entry_obj, "Objective")
        num_mach   = parse_int(entry_mach, "Machines")
        num_jobs   = parse_int(entry_jobs, "Jobs")
        time_limit = parse_float(entry_time, "Time Limit")

        log_message("🔧 Starting model: Obj=$obj_choice | Machines=$num_mach | Jobs=$num_jobs | TimeLimit=$time_limit")

        initialize_problem(objective_choice_in=obj_choice,
                           num_machines=num_mach,
                           num_jobs=num_jobs,
                           time_limit=time_limit)
        solve_initial_model()
        save_initial_gantt("gantt_chart.png")

        update_image(img, "gantt_chart.png")
        set_gtk_property!(status_label, :label, "✅ Model solved.")
        log_message("📊 Model solved successfully.")

        try
            st_exists = false
            pt_exists = false
            cap_exists = false
            dd_exists = false
            w_exists = false
            pfail_exists = false
            chains_exists = false

            try
                st_exists = size(ST, 1) > 0 && size(ST, 2) > 0
            catch; end

            try
                pt_exists = size(PT, 1) > 0 && size(PT, 2) > 0
            catch; end

            try
                cap_exists = length(Cap) > 0
            catch; end

            try
                dd_exists = length(DD) > 0
            catch; end

            try
                w_exists = length(w) > 0
            catch; end

            try
                pfail_exists = size(Pfail, 1) > 0 && size(Pfail, 2) > 0
            catch; end

            try
                chains_exists = length(chains) >= 0
            catch; end

            function update_page(page, view)
                for child in Gtk.GAccessor.children(page)
                    Gtk.destroy!(child)
                end
                push!(page, view)
                showall(page)
            end

            if st_exists
                st_view = matrix_to_textview(ST, "Setup Times")
                update_page(page_ST, st_view)
            end

            if pt_exists
                pt_view = matrix_to_textview(PT, "Processing Times")
                update_page(page_PT, pt_view)
            end

            if cap_exists
                cap_view = vector_to_textview_column(Cap, "M", "Capacities")
                update_page(page_Cap, cap_view)
            end

            if dd_exists
                dd_view = vector_to_textview(DD, "Due Dates")
                update_page(page_DD, dd_view)
            end

            if w_exists
                w_view = vector_to_textview(w, "Weights")
                update_page(page_w, w_view)
            end

            if pfail_exists
                pfail_view = matrix_to_textview(Pfail, "Failure Probabilities")
                update_page(page_Pfail, pfail_view)
            end

            if chains_exists
                chains_view = chains_to_textview(chains, "Chains")
                update_page(page_chains, chains_view)
            end

            showall(notebook)
            log_message("📋 Tables loaded successfully.")
        catch e
            log_message("⚠️ Error loading tables: $(e)")
            println("Error loading tables: ", e)
        end
    catch e
        set_gtk_property!(status_label, :label, "❌ Initialization failed.")
        log_message("❌ Error: $(e)")
        println("Error: ", e)
    end
end

signal_connect(btn_sim, "clicked") do _
    try
        set_gtk_property!(status_label, :label, "⚙️ Simulating failure...")
        m_fail = parse_int(entry_mfail, "Machine Failure #")
        t_fail = parse_float(entry_tfail, "Failure Time")
        ttr    = parse_float(entry_ttr, "Repair Time")

        log_message("⚙️ Simulating failure on Machine $m_fail at t=$t_fail (TTR=$ttr)")
        simulate_failure!(m_fail, t_fail, ttr)
        fname = "updated_gantt_chart_$(iter-1).png"
        update_image(img, fname)

        set_gtk_property!(status_label, :label, "✅ Failure simulated.")
        log_message("✅ Simulation complete.")
    catch e
        set_gtk_property!(status_label, :label, "❌ Simulation failed.")
        log_message("❌ Error: $(e)")
        println("Error: ", e)
    end
end

signal_connect(btn_clear, "clicked") do _
    set_gtk_property!(status_buffer, :text, "")
    log_message("🧹 Logs cleared.")
end

showall(win)
