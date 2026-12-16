###
# Purpose: Define key design features for the RSV vaccine data quality study
# Definitions follow analysis/rsv/rsv_report.md
###

library("tidyverse")

# Design elements ----

# key study dates
# - firstlicence_date: first UK licence of an RSV vaccine (Arexvy, 2023-07-10)
# - start_date: NHS programme start (older adults and pregnancy)
# - end_date: end of observation, will be updated
study_dates <-
  list(
    firstlicence_date = "2023-07-10",
    start_date = "2024-09-01",
    end_date = "2026-11-30"
  ) |>
  lapply(as.Date)

# statistical disclosure control: midpoint rounding to the nearest 6
sdc_threshold <- 6

# routine and catch-up cohorts (by recorded date of birth, always the 1st of the month, as per OpenSAFELY default)
cohort_dates <-
  list(
    routine_dob_from = "1949-09-01", # turning 75 on or after 2024-09-01
    catchup_dob_from = "1944-09-01", # aged 75-79 on 2024-08-31
    catchup_dob_to = "1949-08-31"
  ) |>
  lapply(as.Date)

# Programme phases ----
# Each phase ends the day before the next starts
phase_info <-
  tribble(
    ~phase_label, ~phase_start_date,
    "Pre-licence", "1900-01-01",
    "Pre-programme", "2023-07-10",
    "NHS Launch", "2024-09-01",
    "Year two", "2025-09-01",
    "Year two, 80+ and care homes", "2026-04-01",
    "Year three, at-risk 65-74", "2026-09-01"
  ) |>
  mutate(
    phase_start_date = as.Date(phase_start_date),
    phase_end_date = lead(phase_start_date, 1, study_dates$end_date + 1) - 1,
    phase_label = factor(phase_label, levels = phase_label)
  )

programme_phases <- as.character(phase_info$phase_label[phase_info$phase_start_date >= study_dates$start_date])

# Products ----
# OpenSAFELY-TPP database reference values
# mRESVIA has no TPP product name yet- the pipeline stops on any unmapped name.
vax_product_lookup <- c(
  "abrysvo" = "Abrysvo vaccine powder and solvent for solution for injection 0.5ml vials (Pfizer)",
  "arexvy" = "Arexvy vaccine inj 0.5ml vials (GlaxoSmithKline UK Ltd)",
  "unspecified" = "Respiratory Syncytial Virus (RSV) vaccine"
)

# UK approval dates
approval_lookup <- c(
  arexvy = "2023-07-10",
  abrysvo = "2023-11-29", # exact date to be confirmed
  mresvia = "2025-02-28"
)

# NHS programme product
programme_products <- c("abrysvo")
# licensed for older or at-risk adults only, not for pregnancy or under 18
non_programme_products <- c("arexvy", "mresvia")

# Age and sex groups used in output tables ----
ageband_breaks <- c(-Inf, 14, 18, 51, 60, 65, 75, 80, 90, Inf)
ageband_labels <- c("0-13", "14-17", "18-50", "51-59", "60-64", "65-74", "75-79", "80-89", "90+")

# possible maternal record: female aged 14-50 on vaccination date,
# product Abrysvo or unspecified
maternal_age_min <- 14
maternal_age_max <- 50

# pregnancy context: a PREG_COD code within this many days before or after a dose
pregnancy_window_days <- 280

# maternity RSV doses recorded in RAVS were expected in GP systems by this date
ravs_feed_due_date <- as.Date("2024-10-11")

# interim mother-infant linkage check: linked infant born in the month of the
# first dose or up to this many months later (DOB is the 1st of the month),
# and births up to this many months before the dose (postpartum dose or date error)
infant_months_after <- 4
infant_months_before <- 3

# repeat-dose interval bins (days)
interval_breaks <- c(1, 28, 180, Inf)
interval_labels <- c("1-27", "28-179", "180+")
same_pregnancy_days <- 180

# date difference bins between sources (days)
datediff_breaks <- c(-Inf, 0, 3, 7, 14, Inf)
datediff_labels <- c("0", "1-3", "4-7", "8-14", "15+")
