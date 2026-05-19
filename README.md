# Adaptive Job Scheduling with Failure Simulation

> An interactive GUI for multi-machine job scheduling with real-time failure simulation, dynamic rescheduling, and Gantt chart visualization — built in Julia.

[![Julia](https://img.shields.io/badge/Julia-1.9+-9558B2?logo=julia&logoColor=white)](https://julialang.org/)
[![JuMP](https://img.shields.io/badge/JuMP-Optimization-004225)](https://jump.dev/)

---

## 🏗 Tech Stack

| Layer | Tool |
|---|---|
| Language | Julia 1.9+ |
| Optimization | JuMP + HiGHS |
| GUI | Gtk.jl |
| Visualization | Plots.jl |

---

## 🚀 Features

### Optimization Objectives
Choose from 3 scheduling objectives at runtime:
1. **Weighted Tardiness** — minimize the weighted delay across all jobs
2. **Makespan Minimization** — minimize the total completion time
3. **Earliness + Tardiness** — balance early and late completions

### Scheduling Constraints
- Machine capacity limits
- Job-specific setup and processing times
- Due dates and job weights
- Chain constraints (jobs that must follow a sequence)
- Machine failure probability (used as a soft penalty in the objective)

### Machine Failure Simulation
Simulate realistic failures mid-schedule:
- Choose **which machine** fails
- Choose **when** it fails (time `t_fail`)
- Choose the **repair duration** (Time-To-Repair)

The solver then automatically:
- Preserves already-completed job portions
- Re-solves the reduced model for remaining jobs
- Prevents rescheduled jobs from overlapping with downtime windows
- Generates an updated Gantt chart for each failure event

### GUI
The Gtk-based interface provides:
- Input fields for number of machines, jobs, and objective
- **Initialize** and **Solve** buttons
- Failure simulation panel
- Live-updating Gantt chart viewer
- Read-only data tables for: Setup Times, Processing Times, Capacities, Due Dates, Weights, Failure Probabilities, and Job Chains

---

## 🛠 Installation

**Requirements:** Julia 1.9 or higher

1. Clone the repository:
```bash
git clone https://github.com/priyqnk/scheduler-gui.git
cd scheduler-gui
```

2. Install dependencies from the Julia REPL:
```julia
using Pkg
Pkg.activate(".")
Pkg.instantiate()
```

---

## 🏃 Usage

**Launch the GUI:**
```bash
julia run.jl
```

Or from within the Julia REPL:
```julia
include("run.jl")
```

**Run the headless demo** (no GUI, outputs Gantt chart PNGs directly):
```julia
include("src/backend.jl")
main_demo()
```
This will generate `gantt_chart.png` and `updated_gantt_chart_1.png` etc. in the working directory.

---

## 📁 Project Structure

```
scheduler-gui/
├── run.jl              # Entry point — launches the full GUI
├── Project.toml        # Julia package dependencies
├── src/
│   ├── backend.jl      # Optimization models, failure simulation, Gantt plotting
│   └── frontend.jl     # Gtk GUI layout and event handlers
└── assets/             # Generated Gantt chart images (gitignored)
```

---

## 📈 How It Works

1. **Initialize** — Randomly generates job parameters (setup/processing times, due dates, weights, failure probabilities, chain constraints).
2. **Solve** — Builds and solves a Mixed-Integer Program (MIP) using JuMP + HiGHS. The model assigns each job to a machine and determines start/end times.
3. **Simulate Failure** — When a machine fails at time `t`, the solver partitions jobs into completed, in-progress, and remaining. It builds a new reduced MIP for unfinished jobs, respecting the downtime window.
4. **Visualize** — A Gantt chart is generated after every solve, showing each job's time block per machine, with gray blocks marking machine downtime.
