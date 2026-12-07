###
# Purpose:
# - Functions for the RSV vaccination data quality analysis:
# 1. general utilities
# 2. summary table helpers
# 3. dummy data simulation (local runs only)
###

# 1. General utility functions ----

roundmid_any <- function(x, to = 1) {
  # like ceiling_any, but centres on the (integer) midpoint of the rounding points
  if (to == 0) {
    x
  } else {
    ceiling(x / to) * to - (floor(to / 2) * (x != 0))
  }
}

# age in completed years on `date` for a given date of birth
age_years <- function(dob, date) {
  y <- lubridate::year(date) - lubridate::year(dob)
  before_birthday <-
    (lubridate::month(date) * 100L + lubridate::mday(date)) <
    (lubridate::month(dob) * 100L + lubridate::mday(dob))
  as.integer(y - before_birthday)
}

# OpenSAFELY sets every date of birth to the 1st of the month, so the true age lies between the age from the last day of the birth month (age_late) and the age from the recorded date (age). 
# An age rule [lo, hi] is "possibly met" if any true date of birth within the birth month satisfies it.
age_rule_met <- function(age, age_late, lo, hi = Inf) {
  !is.na(age) & age >= lo & age_late <= hi
}

assign_phase <- function(date) {
  cut(
    date,
    breaks = c(phase_info$phase_start_date, as.Date(Inf)),
    labels = as.character(phase_info$phase_label),
    right = FALSE
  )
}

assign_ageband <- function(age) {
  cut(age, breaks = ageband_breaks, labels = ageband_labels, right = FALSE) |>
    forcats::fct_na_value_to_level("unknown")
}

# write the unrounded table (for checking on the server) and the rounded table (for release)
write_table_pair <- function(data, output_dir, file_name, count_cols) {
  readr::write_csv(
    data,
    fs::path(output_dir, paste0(file_name, "_unrounded.csv"))
  )
  data |>
    dplyr::mutate(
      dplyr::across(dplyr::any_of(count_cols), ~ roundmid_any(.x, sdc_threshold))
    ) |>
    readr::write_csv(fs::path(output_dir, paste0(file_name, ".csv")))
}


# 2. Summary table functions ----

# ---- helper A: counts of records and patients by group, with fixed denominators ----
make_summary_table_total <- function(data, group_vars,
                                     denom_records_initial, denom_patients_initial) {
  data |>
    dplyr::group_by(dplyr::across(dplyr::all_of(group_vars))) |>
    dplyr::summarise(
      n_records = dplyr::n_distinct(event_id),
      n_patients = dplyr::n_distinct(patient_id),
      .groups = "drop"
    ) |>
    dplyr::mutate(
      denom_records_total = .env$denom_records_initial,
      denom_patients_total = .env$denom_patients_initial
    )
}

# ---- helper B: number of flags per record (Table 0) ----
make_flag_count_table <- function(flag_data, denominator) {
  flag_counts <-
    flag_data |>
    dplyr::distinct(event_id, flag_type) |>
    dplyr::count(event_id, name = "flag_count")

  out <- flag_counts |> dplyr::count(flag_count, name = "n_records")

  dplyr::bind_rows(
    tibble::tibble(flag_count = 0L, n_records = denominator - sum(out$n_records)),
    out
  ) |>
    dplyr::mutate(denom_records_total = denominator) |>
    dplyr::arrange(flag_count)
}

# ---- helper C: interval table with group and total denominators ----
make_interval_table <- function(data, group_vars) {
  denom_df_group <-
    data |>
    dplyr::group_by(dplyr::across(dplyr::all_of(group_vars))) |>
    dplyr::summarise(
      denom_intervals_group = dplyr::n(),
      denom_patients_group = dplyr::n_distinct(patient_id),
      .groups = "drop"
    )

  data |>
    dplyr::group_by(dplyr::across(dplyr::all_of(c(group_vars, "interval_bin")))) |>
    dplyr::summarise(
      n_intervals = dplyr::n(),
      n_patients = dplyr::n_distinct(patient_id),
      .groups = "drop"
    ) |>
    dplyr::left_join(denom_df_group, by = group_vars) |>
    dplyr::mutate(
      denom_intervals_total = nrow(data),
      denom_patients_total = dplyr::n_distinct(data$patient_id)
    )
}

# ---- helper D: smallest absolute date difference between two sets of dates ----
# returns NA if either set is empty
min_abs_date_diff <- function(dates1, dates2) {
  if (length(dates1) == 0 || length(dates2) == 0) {
    return(NA_real_)
  }
  min(abs(outer(as.numeric(dates1), as.numeric(dates2), "-")))
}

# ---- helper E: pregnancy code (PREG_COD) around each dose ----
# data: one row per dose with patient_id, vax_date and the key columns in `keys`.
# Returns one row per key with pregnancy_context:
#   "before_and_after", "before_only", "after_only" or "none",
# where before = code in the window days up to and including the dose date,
# after = code in the window days after the dose date.
add_pregnancy_context <- function(data, pregnancy_codes, keys, window = pregnancy_window_days) {
  near <-
    data |>
    dplyr::select(dplyr::all_of(unique(c(keys, "patient_id", "vax_date")))) |>
    dplyr::inner_join(pregnancy_codes, by = "patient_id", relationship = "many-to-many") |>
    dplyr::mutate(diff_days = as.numeric(event_date - vax_date)) |>
    dplyr::filter(abs(diff_days) <= window) |>
    dplyr::group_by(dplyr::across(dplyr::all_of(keys))) |>
    dplyr::summarise(
      code_before = any(diff_days <= 0),
      code_after = any(diff_days > 0),
      .groups = "drop"
    )

  data |>
    dplyr::distinct(dplyr::across(dplyr::all_of(keys))) |>
    dplyr::left_join(near, by = keys) |>
    dplyr::mutate(
      pregnancy_context = dplyr::case_when(
        code_before & code_after ~ "before_and_after",
        code_before ~ "before_only",
        code_after ~ "after_only",
        TRUE ~ "none"
      )
    ) |>
    dplyr::select(-code_before, -code_after)
}


# 3. Dummy data (local runs only) ----
# The ehrQL dummy data have random product names and dates. We replace them with plausible RSV records and add errors the pipeline should detect.

make_dummy_rsv <- function(patient_ids, seed = 123) {
  set.seed(seed)
  n <- length(patient_ids)
  prog_dates <- seq(study_dates$start_date, study_dates$end_date, by = "day")
  rdate <- function(k, from, to) sample(seq(as.Date(from), as.Date(to), by = "day"), k, replace = TRUE)
  first_of_month <- function(d) lubridate::floor_date(d, "month")

  group <- sample(
    c("older", "maternal", "atrisk", "other_adult", "child"),
    n, replace = TRUE, prob = c(0.45, 0.35, 0.10, 0.08, 0.02)
  )

  patients <-
    tibble::tibble(patient_id = patient_ids, group = group) |>
    dplyr::mutate(
      birth_date = first_of_month(dplyr::case_when(
        group == "older" ~ rdate(n, "1925-01-01", "1951-08-01"),
        group == "maternal" ~ rdate(n, "1978-01-01", "2009-01-01"),
        group == "atrisk" ~ rdate(n, "1952-01-01", "1961-06-01"),
        group == "other_adult" ~ rdate(n, "1960-01-01", "1995-01-01"),
        group == "child" ~ rdate(n, "2010-01-01", "2024-01-01")
      )),
      sex = dplyr::if_else(
        group == "maternal", "female",
        sample(c("female", "male"), n, replace = TRUE)
      ),
      death_date = dplyr::if_else(
        runif(n) < 0.03,
        rdate(n, "2024-10-01", "2026-11-30"),
        as.Date(NA)
      ),
      region = sample(
        c("North East", "North West", "Yorkshire and The Humber", "East Midlands",
          "West Midlands", "East", "London", "South East", "South West"),
        n, replace = TRUE
      ),
      imd_quintile = sample(c(1:5, NA), n, replace = TRUE, prob = c(rep(0.19, 5), 0.05)),
      care_home_address = group == "other_adult" & runif(n) < 0.3,
      care_home_code_date = dplyr::if_else(
        group %in% c("older", "other_adult") & runif(n) < 0.08,
        rdate(n, "2015-01-01", "2024-01-01"), as.Date(NA)
      ),
      # at-risk components (evaluated at the first RSV record from 2026-09-01), but add some at-risk patients to have none
      atrisk_crd = group == "atrisk" & runif(n) < 0.45,
      atrisk_asthma = group == "atrisk" & runif(n) < 0.15,
      atrisk_immuno_disease = group == "atrisk" & runif(n) < 0.25,
      atrisk_immuno_treatment = group == "atrisk" & runif(n) < 0.15
    )

  # baseline: one dose per patient, dated in the phase where the group is eligible
  base <-
    patients |>
    dplyr::transmute(
      patient_id, group, birth_date,
      vax_date = dplyr::case_when(
        group == "older" ~ pmax(birth_date + lubridate::years(75), study_dates$start_date) +
          sample(0:200, n, replace = TRUE),
        group == "atrisk" ~ rdate(n, "2026-09-01", "2026-11-30"),
        group == "other_adult" ~ rdate(n, "2026-04-01", "2026-11-30"),
        TRUE ~ sample(prog_dates, n, replace = TRUE)
      ),
      vax_date = pmin(vax_date, study_dates$end_date),
      vax_product_short = dplyr::case_when(
        group == "maternal" ~ sample(c("abrysvo", "unspecified"), n, TRUE, prob = c(0.8, 0.2)),
        group == "child" ~ sample(c("abrysvo", "arexvy"), n, TRUE),
        TRUE ~ sample(c("abrysvo", "unspecified", "arexvy"), n, TRUE, prob = c(0.85, 0.1, 0.05))
      )
    )

  # later-pregnancy dose for some maternal patients (expected repeat, >= 180 days)
  later_preg <-
    base |>
    dplyr::filter(group == "maternal") |>
    dplyr::slice_sample(prop = 0.1) |>
    dplyr::mutate(vax_date = vax_date + sample(300:700, dplyr::n(), TRUE))

  vax <- dplyr::bind_rows(base, later_preg)
  m <- nrow(vax)

  # add errors to the vaccinations table
  idx <- sample(m)
  take <- function(k) {
    out <- idx[seq_len(k)]
    idx <<- idx[-seq_len(k)]
    out
  }
  k <- max(5, floor(0.02 * m))

  i <- take(k); vax$vax_date[i] <- rdate(length(i), "2018-01-01", "2023-07-09") # pre-licence
  i <- take(k); vax$vax_date[i] <- rdate(length(i), "2023-07-10", "2024-08-31") # pre-programme
  i <- take(k); vax$vax_product_short[i] <- "arexvy"  # non-programme product
  i <- take(k); vax$vax_date[i] <- vax$vax_date[i] + 365 * 2    # some become future dates
  i <- take(k) # older adults not yet eligible
  vax$vax_date[i] <- pmax(vax$birth_date[i] + lubridate::years(70), study_dates$start_date)

  dup <- vax[take(k), ] # same-day same product
  mixed <- vax[take(k), ]   # same-day mixed product
  mixed$vax_product_short <- dplyr::if_else(mixed$vax_product_short == "unspecified", "abrysvo", "unspecified")
  repeat_short <- vax[take(2 * k), ]    # repeat doses, all bins
  repeat_short$vax_date <- repeat_short$vax_date + sample(c(1:27, 28:179, 180:500), nrow(repeat_short), TRUE)

  vax <- dplyr::bind_rows(vax, dup, mixed, repeat_short)

  # vaccinations table: some doses only reach other sources. Maternal doses are
  # missing more often, especially before the RAVS feed into GP records was due
  # (scenario of protocol section 4.4: maternity doses only as SNOMED codes)
  p_table <- dplyr::case_when(
    vax$group == "maternal" & vax$vax_date < ravs_feed_due_date ~ 0.5,
    vax$group == "maternal" ~ 0.8,
    TRUE ~ 0.95
  )
  rsv_vax_table <-
    vax |>
    dplyr::filter(runif(dplyr::n()) < p_table) |>
    dplyr::transmute(
      patient_id,
      vax_date = dplyr::if_else(runif(dplyr::n()) < 0.005, as.Date(NA), vax_date),
      vax_product = unname(vax_product_lookup[vax_product_short])
    )

  # SNOMED: most doses (slightly more for maternal doses), 15% with shifted dates
  rsv_vax_snomed <-
    vax |>
    dplyr::filter(runif(dplyr::n()) < dplyr::if_else(group == "maternal", 0.8, 0.7)) |>
    dplyr::transmute(
      patient_id,
      vax_date = vax_date + dplyr::if_else(
        runif(dplyr::n()) < 0.15, sample(c(-20:-1, 1:20), dplyr::n(), TRUE), 0L
      ),
      vax_snomed = sample(c("1303503001", "1853491000000104"), dplyr::n(), TRUE, prob = c(0.3, 0.7))
    )

  rsv_vax_drug <-
    vax |>
    dplyr::filter(runif(dplyr::n()) < 0.25) |>
    dplyr::transmute(
      patient_id,
      vax_date,
      vax_dmd = dplyr::if_else(vax_product_short == "arexvy", "42223111000001107", "42605811000001109")
    )

  rsv_decline_contra <-
    base |>
    dplyr::filter(runif(dplyr::n()) < 0.05) |>
    dplyr::transmute(
      patient_id,
      event_date = vax_date + sample(-200:200, dplyr::n(), TRUE),
      event_snomed = sample(c("1853501000000105", "1853511000000107"), dplyr::n(), TRUE)
    )

  # pregnancy codes (PREG_COD): 1-4 codes from ~200 days before to ~40 days
  # after most maternal doses; none for 15% (pregnancy not coded); a few
  # unrelated codes in other women
  pregnancy_codes <-
    dplyr::bind_rows(
      vax |>
        dplyr::filter(group == "maternal", runif(dplyr::n()) < 0.85) |>
        dplyr::mutate(n_codes = sample(1:4, dplyr::n(), TRUE)) |>
        tidyr::uncount(n_codes) |>
        dplyr::transmute(patient_id, event_date = vax_date + sample(-200:40, dplyr::n(), TRUE)),
      patients |>
        dplyr::filter(sex == "female", group != "maternal", runif(dplyr::n()) < 0.05) |>
        dplyr::transmute(patient_id, event_date = rdate(dplyr::n(), "2022-10-01", "2026-11-30"))
    ) |>
    dplyr::distinct()

  # infants with a recorded mother (parents table): 70% of maternal doses have a
  # linked infant born 0-90 days after the dose, plus some older siblings and
  # infants of mothers outside the RSV cohort. DOB is the 1st of the month.
  linked <-
    base |>
    dplyr::filter(group == "maternal", runif(dplyr::n()) < 0.7) |>
    dplyr::transmute(mother_id = patient_id, birth_date = vax_date + sample(0:90, dplyr::n(), TRUE))
  siblings <-
    base |>
    dplyr::filter(group == "maternal", runif(dplyr::n()) < 0.1) |>
    dplyr::transmute(mother_id = patient_id, birth_date = vax_date - sample(200:600, dplyr::n(), TRUE))
  infants <-
    dplyr::bind_rows(
      linked, siblings,
      tibble::tibble(mother_id = max(patient_ids) + 10000 + 1:200,
                     birth_date = rdate(200, "2023-07-01", "2026-11-30"))
    ) |>
    dplyr::filter(birth_date >= as.Date("2023-07-01")) |>
    dplyr::mutate(patient_id = max(patient_ids) + dplyr::row_number(),
                  birth_date = first_of_month(birth_date)) |>
    dplyr::select(patient_id, birth_date, mother_id)

  registrations <-
    patients |>
    dplyr::transmute(
      patient_id,
      registration_start_date = pmax(birth_date, as.Date("2000-01-01")),
      deregistration_date = dplyr::if_else(
        runif(n) < 0.03, rdate(n, "2023-01-01", "2026-06-01"), as.Date(NA)
      )
    )

  first_dates <-
    dplyr::bind_rows(
      dplyr::select(rsv_vax_table, patient_id, vax_date),
      dplyr::select(rsv_vax_snomed, patient_id, vax_date),
      dplyr::select(rsv_vax_drug, patient_id, vax_date)
    ) |>
    dplyr::group_by(patient_id) |>
    dplyr::summarise(first_rsv_date = suppressWarnings(min(vax_date, na.rm = TRUE)), .groups = "drop")

  dataset <-
    patients |>
    dplyr::select(-group) |>
    dplyr::inner_join(first_dates, by = "patient_id") |>
    dplyr::relocate(first_rsv_date, .after = patient_id)

  list(
    dataset = dataset,
    rsv_vax_table = rsv_vax_table,
    rsv_vax_snomed = rsv_vax_snomed,
    rsv_vax_drug = rsv_vax_drug,
    rsv_decline_contra = rsv_decline_contra,
    pregnancy_codes = pregnancy_codes,
    registrations = registrations,
    infants = infants
  )
}
