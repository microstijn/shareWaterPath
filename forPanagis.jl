

# Package & environment 

using Pkg
Pkg.activate(joinpath(@__DIR__, ".."))

using CSV
using DataFrames
using Logging

# Assumptions
# Lets first get to the HDI invariant assumptions.

# Assumption 2A: Sewer connection annual change 
# (Expressed as an absolute change in the fraction, e.g., 0.02 = +2%)
SEWER_ANNUAL_CHANGE = Dict(
    "SSP1" => 0.02,
    "SSP2" => 0.01,
    "SSP3" => -0.002,
    # SSP4 is conditional, handled in the function
    "SSP5" => 0.025
)

# Assumption 2A: WWT efficiency annual change
WWT_ANNUAL_CHANGE = Dict(
    "SSP1" => 0.015,
    "SSP2" => 0.01,
    "SSP3" => -0.005,
    # SSP4 is conditional, handled in the function
    "SSP5" => 0.02
)

# Assumption 2C: WWT efficiency 2050 targets (ceilings)
WWT_TARGET_CEILING = Dict(
    "SSP1" => 0.95,
    "SSP2" => 0.90,
    "SSP3" => 0.85,
    "SSP4" => 0.85, # From Assumption Set 2 list
    "SSP5" => 0.95
)

# Assumption 2B: On-site management fractions (by HDI)
# I define a function to get the correct management fraction dict
function get_management_fractions(hdi::Float64, ssp::String)
    # Get HDI key
    hdi_key = if hdi > 0.62
        :hdi_gt_062
    elseif hdi > 0.55
        :hdi_055_062
    elseif hdi > 0.42
        :hdi_042_055
    else
        :hdi_lt_042
    end

    # Define the nested dictionary of all assumptions
    # Using proxies for SSP2 & SSP4 as they are not in the source doc and i dont feel like searching
    management_dict = Dict(
        :hdi_gt_062 => Dict(
            "SSP1" => (septic=(poor=0.0, sat=0.0, exc=1.0), pit=(poor=0.0, sat=0.0, exc=1.0)),
            "SSP2" => (septic=(poor=0.0, sat=0.0, exc=1.0), pit=(poor=0.0, sat=0.0, exc=1.0)), # Proxy
            "SSP3" => (septic=(poor=0.1, sat=0.1, exc=0.8), pit=(poor=0.0, sat=0.1, exc=0.9)),
            "SSP4" => (septic=(poor=0.1, sat=0.1, exc=0.8), pit=(poor=0.0, sat=0.1, exc=0.9)), # Proxy
            "SSP5" => (septic=(poor=0.0, sat=0.1, exc=0.9), pit=(poor=0.0, sat=0.0, exc=1.0))
        ),
        :hdi_055_062 => Dict(
            "SSP1" => (septic=(poor=0.0, sat=0.1, exc=0.9), pit=(poor=0.1, sat=0.2, exc=0.7)),
            "SSP2" => (septic=(poor=0.0, sat=0.1, exc=0.9), pit=(poor=0.1, sat=0.2, exc=0.7)), # Proxy
            "SSP3" => (septic=(poor=0.1, sat=0.2, exc=0.7), pit=(poor=0.3, sat=0.2, exc=0.5)),
            "SSP4" => (septic=(poor=0.1, sat=0.2, exc=0.7), pit=(poor=0.3, sat=0.2, exc=0.5)), # Proxy
            "SSP5" => (septic=(poor=0.0, sat=0.2, exc=0.8), pit=(poor=0.2, sat=0.2, exc=0.6))
        ),
        :hdi_042_055 => Dict(
            "SSP1" => (septic=(poor=0.1, sat=0.4, exc=0.5), pit=(poor=0.1, sat=0.4, exc=0.5)),
            "SSP2" => (septic=(poor=0.1, sat=0.4, exc=0.5), pit=(poor=0.1, sat=0.4, exc=0.5)), # Proxy
            "SSP3" => (septic=(poor=0.3, sat=0.4, exc=0.3), pit=(poor=0.3, sat=0.4, exc=0.3)),
            "SSP4" => (septic=(poor=0.3, sat=0.4, exc=0.3), pit=(poor=0.3, sat=0.4, exc=0.3)), # Proxy
            "SSP5" => (septic=(poor=0.2, sat=0.4, exc=0.4), pit=(poor=0.2, sat=0.4, exc=0.4))
        ),
        :hdi_lt_042 => Dict(
            "SSP1" => (septic=(poor=0.7, sat=0.2, exc=0.1), pit=(poor=0.1, sat=0.4, exc=0.5)),
            "SSP2" => (septic=(poor=0.7, sat=0.2, exc=0.1), pit=(poor=0.1, sat=0.4, exc=0.5)), # Proxy
            "SSP3" => (septic=(poor=0.9, sat=0.1, exc=0.0), pit=(poor=0.3, sat=0.4, exc=0.3)),
            "SSP4" => (septic=(poor=0.9, sat=0.1, exc=0.0), pit=(poor=0.3, sat=0.4, exc=0.3)), # Proxy
            "SSP5" => (septic=(poor=0.8, sat=0.2, exc=0.0), pit=(poor=0.2, sat=0.4, exc=0.4))
        )
    )

    # Handle missing by returning default
    if haskey(management_dict, hdi_key) && haskey(management_dict[hdi_key], ssp)
        return management_dict[hdi_key][ssp]
    else
        println("Warning: Missing management fraction for HDI key $hdi_key and SSP $ssp. Using default.")
        return (septic=(poor=0.33, sat=0.34, exc=0.33), pit=(poor=0.33, sat=0.34, exc=0.33))
    end
end


"""
Projects sanitation for a single country row from 2020 to 2050.
"""
function project_sanitation(row::DataFrameRow)
    # Initialize results array and parameters
    results = []
    ssps = ["SSP1", "SSP2", "SSP3", "SSP4", "SSP5"]
    years = 2020:2050

    # Get baselines from the row, handle potential missing values
    baseline_hdi = coalesce(row.hdi, 0.0) # Use 0 if missing, will map to lowest category
    baseline_sewer_urb = coalesce(row.flushSewer_urb, 0.0)
    baseline_sewer_rur = coalesce(row.flushSewer_rur, 0.0)
    baseline_wwt_urb = coalesce(row.sewageTreated_urb, 0.0)
    baseline_wwt_rur = coalesce(row.sewageTreated_rur, 0.0)

    # Static on-site fractions (handle missings)
    baseline_septic_frac_urb = coalesce(row.flushSeptic_urb, 0.0)
    baseline_septic_frac_rur = coalesce(row.flushSeptic_rur, 0.0)
    baseline_pit_frac_urb = coalesce(row.pitNoSlab_urb, 0.0) + coalesce(row.pitSlab_urb, 0.0) + coalesce(row.flushPit_urb, 0.0)
    baseline_pit_frac_rur = coalesce(row.pitNoSlab_rur, 0.0) + coalesce(row.pitSlab_rur, 0.0) + coalesce(row.flushPit_rur, 0.0)

    # Set initial state for all SSPs
    ssp_states = Dict(ssp => (
        sewer_urb = baseline_sewer_urb,
        sewer_rur = baseline_sewer_rur,
        wwt_urb = baseline_wwt_urb,
        wwt_rur = baseline_wwt_rur
    ) for ssp in ssps)

    # Run projection loop
    for year in years
        for ssp in ssps
            local current_sewer_urb, current_sewer_rur, current_wwt_urb, current_wwt_rur

            if year == 2020
                # Record baseline year
                current_sewer_urb = baseline_sewer_urb
                current_sewer_rur = baseline_sewer_rur
                current_wwt_urb = baseline_wwt_urb
                current_wwt_rur = baseline_wwt_rur
            else
                # Project next year
                prev_state = ssp_states[ssp]

                # Handle SSP4 conditional rates 
                is_rich = baseline_hdi > 0.7 # Define Rich/Poor threshold

                sewer_change = if ssp == "SSP4"
                    is_rich ? 0.02 : -0.002 # Rich: +2.0%, Poor: -0.2%
                else
                    SEWER_ANNUAL_CHANGE[ssp]
                end

                wwt_change = if ssp == "SSP4"
                    is_rich ? 0.015 : -0.005 # Rich: +1.5%, Poor: -0.5%
                else
                    WWT_ANNUAL_CHANGE[ssp]
                end

                # Apply Assumption 2A: Sewer Connection (cap at 1.0) 
                current_sewer_urb = min(1.0, prev_state.sewer_urb + sewer_change)
                current_sewer_rur = min(1.0, prev_state.sewer_rur + sewer_change)

                # Apply Assumption 2A+C: WWT Efficiency (apply ceiling)
                target = WWT_TARGET_CEILING[ssp]

                current_wwt_urb = (prev_state.wwt_urb < target) ?
                    min(prev_state.wwt_urb + wwt_change, target) :
                    prev_state.wwt_urb
                current_wwt_urb = min(1.0, max(0.0, current_wwt_urb)) # Ensure bounds [0, 1]

                current_wwt_rur = (prev_state.wwt_rur < target) ?
                    min(prev_state.wwt_rur + wwt_change, target) :
                    prev_state.wwt_rur
                current_wwt_rur = min(1.0, max(0.0, current_wwt_rur)) # Ensure bounds [0, 1]

                # Store new state
                ssp_states[ssp] = (
                    sewer_urb = current_sewer_urb,
                    sewer_rur = current_sewer_rur,
                    wwt_urb = current_wwt_urb,
                    wwt_rur = current_wwt_rur
                )
            end

            # Apply Assumption 2B: On-site Management (State-based) 
            fractions = get_management_fractions(baseline_hdi, ssp)

            # Calculate managed sub-fractions based on baseline total fraction
            septic_poor_urb = baseline_septic_frac_urb * fractions.septic.poor
            septic_sat_urb  = baseline_septic_frac_urb * fractions.septic.sat
            septic_exc_urb  = baseline_septic_frac_urb * fractions.septic.exc
            pit_poor_urb    = baseline_pit_frac_urb * fractions.pit.poor
            pit_sat_urb     = baseline_pit_frac_urb * fractions.pit.sat
            pit_exc_urb     = baseline_pit_frac_urb * fractions.pit.exc

            septic_poor_rur = baseline_septic_frac_rur * fractions.septic.poor
            septic_sat_rur  = baseline_septic_frac_rur * fractions.septic.sat
            septic_exc_rur  = baseline_septic_frac_rur * fractions.septic.exc
            pit_poor_rur    = baseline_pit_frac_rur * fractions.pit.poor
            pit_sat_rur     = baseline_pit_frac_rur * fractions.pit.sat
            pit_exc_rur     = baseline_pit_frac_rur * fractions.pit.exc

            # Push results
            push!(results, (
                gid = row.gid,
                iso3 = row.iso3,
                year = year,
                ssp = ssp,
                hdi_baseline = round(baseline_hdi, digits=4), # Round HDI

                # Projected sewer fractions
                sewer_frac_urb = round(current_sewer_urb, digits=4),
                sewer_frac_rur = round(current_sewer_rur, digits=4),

                # Projected WWT efficiency
                wwt_eff_urb = round(current_wwt_urb, digits=4),
                wwt_eff_rur = round(current_wwt_rur, digits=4),

                # Static on-site fractions (for context)
                septic_frac_urb = round(baseline_septic_frac_urb, digits=4),
                septic_frac_rur = round(baseline_septic_frac_rur, digits=4),
                pit_frac_urb = round(baseline_pit_frac_urb, digits=4),
                pit_frac_rur = round(baseline_pit_frac_rur, digits=4),

                # Projected management (sub-fractions - rounded)
                septic_poor_urb = round(septic_poor_urb, digits=4),septic_sat_urb=round(septic_sat_urb, digits=4), septic_exc_urb=round(septic_exc_urb, digits=4),
                pit_poor_urb = round(pit_poor_urb, digits=4), pit_sat_urb=round(pit_sat_urb, digits=4), pit_exc_urb=round(pit_exc_urb, digits=4),
                septic_poor_rur = round(septic_poor_rur, digits=4), septic_sat_rur=round(septic_sat_rur, digits=4), septic_exc_rur=round(septic_exc_rur, digits=4),
                pit_poor_rur = round(pit_poor_rur, digits=4), pit_sat_rur=round(pit_sat_rur, digits=4), pit_exc_rur=round(pit_exc_rur, digits=4),
                )
            )
        end
    end
    return results
end

# =============================================================
# Now lets use the function to project into the future. 
# =============================================================

# Load data
d = raw"D:\Waterpath\assumptions\waterpath-toolkit\nl_gr_ug_ba\isodata.csv"

df_iso = CSV.read(d, DataFrame, missingstring=["NA", "N/A", "", "-"])

# Handle potential parsing issues (ensure numeric types)
# no automatic conversions in julia (usually) so we have to make sure stuff is numeric.  
numeric_cols_pop = [:population, :fraction_urban_pop]
numeric_cols_san = [:hdi, :flushSewer_urb, :flushSewer_rur, :sewageTreated_urb, :sewageTreated_rur,
                    :flushSeptic_urb, :flushSeptic_rur, :pitNoSlab_urb, :pitSlab_urb, :flushPit_urb,
                    :pitNoSlab_rur, :pitSlab_rur, :flushPit_rur]

for col in union(numeric_cols_pop, numeric_cols_san)
    if eltype(df_iso[!, col]) <: AbstractString
        # replace errors with missing
         df_iso[!, col] = parse.(Float64, replace.(df_iso[!, col], "," => "."), errors=:missing)
    elseif !(eltype(df_iso[!, col]) <: Union{Missing, Number})
         df_iso[!, col] = convert.(Union{Missing, Float64}, df_iso[!, col])
    end
     # Ensure no NaNs
    df_iso[!, col] = replace(df_iso[!, col], NaN => missing)
end

# Initialize result collector
all_sanitation_results = [] 

# Iterate over each country and run projections
total_rows = nrow(df_iso)
for (i, row) in enumerate(eachrow(df_iso))
    append!(all_sanitation_results, project_sanitation(row))
end

# Convert results to DataFrames
df_sanitation_all = DataFrame(all_sanitation_results)

# Write to file
bpath = raw"D:\Waterpath\assumptions\output"
for (f, nam) in zip([df_livestock_all], ["_livestock.csv"])
    CSV.write(joinpath(bpath, nam), f) 
end