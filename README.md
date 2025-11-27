\# 📊 Adaptive Job Scheduling with Failure Simulation (Julia + JuMP + Gtk)



This project implements an \*\*interactive scheduling GUI\*\* for multi-machine job scheduling with:

\- Tardiness / Makespan / Earliness+Tardiness optimization  

\- Machine failure simulation  

\- Dynamic rescheduling  

\- Real-time Gantt chart generation  

\- Visual data tables for all parameters  



Built using:

\- \*\*JuMP + HiGHS\*\* for optimization  

\- \*\*Gtk.jl\*\* for GUI  

\- \*\*Plots.jl\*\* for Gantt charts  



---



\## 🚀 Features



\### ✔ Optimization Models

Supports 3 objective modes:

1\. \*\*Weighted Tardiness\*\*

2\. \*\*Makespan Minimization\*\*

3\. \*\*Earliness + Tardiness\*\*



\### ✔ Supports:

\- Machine capacities  

\- Setup + processing times  

\- Due dates  

\- Job weights  

\- Chain constraints  

\- Machine failure probabilities  



\### ✔ Failure Simulation

You can simulate:

\- Any machine failing  

\- At any time  

\- With any repair duration (TTR)



The scheduler:

\- Reschedules remaining jobs  

\- Preserves completed portions  

\- Prevents overlap into downtime windows  

\- Produces updated Gantt charts  



---



\## 🖥 GUI Overview



The GUI provides:

\- Parameter inputs (machines, jobs, objective)

\- Buttons for initialization and solving

\- Failure simulation pane

\- Auto-updating Gantt chart display

\- Read-only tables for:

&nbsp; - Setup Times (ST)

&nbsp; - Processing Times (PT)

&nbsp; - Capacities

&nbsp; - Due Dates

&nbsp; - Weights

&nbsp; - Failure Probabilities

&nbsp; - Chains



---



\## 🛠 Installation



1\. Install Julia (version 1.9 recommended)

2\. Install required packages:



```julia

using Pkg

Pkg.activate(".")

Pkg.instantiate()



