###
# Purpose:
# - Import event-level RSV vaccination records from three sources,
# - Construct the data quality flags defined in analysis/rsv/rsv_report.md, and write descriptive summary tables (unrounded and midpoint-6 rounded).
# Record-level flags (sections 3.1-3.5) use the vaccinations table, the only source with a product name. Section 3.6 compares all three sources.
###

# Preliminaries ----

library(tidyverse)
library(lubridate)
library(arrow)
library(here)
library(fs)

source(here("analysis", "rsv", "0_rsv_design.R"))
source(here("analysis", "rsv", "fn_rsv_data_quality.R"))

output_dir <- here("output", "rsv", "rsv_data_quality")
output_dirs <- list(
  consistency = path(output_dir, "consistency"),
  eligibility = path(output_dir, "eligibility"),
  repeat_dose = path(output_dir, "repeat_dose"),
  sources = path(output_dir, "sources"),
  linkage = path(output_dir, "linkage")
)
walk(output_dirs, dir_create)
options(width = 200)


# 1. Import extract ----

localrun <- Sys.getenv("OPENSAFELY_BACKEND") %in% c("", "expectations")
extract_dir <- here("output", "rsv", "extract_rsv")
read_extract <- function(name) read_feather(path(extract_dir, paste0(name, ".arrow")))

if (localrun) {
  dummy <- make_dummy_rsv(read_extract("dataset")$patient_id, seed = 123)
  list2env(dummy, environment())
} else {
  dataset <- read_extract("dataset")
  rsv_vax_table <- read_extract("rsv_vax_table")
  rsv_vax_snomed <- read_extract("rsv_vax_snomed")
  rsv_vax_drug <- read_extract("rsv_vax_drug")
  rsv_decline_contra <- read_extract("rsv_decline_contra")
  pregnancy_codes <- read_extract("pregnancy_codes")
  registrations <- read_extract("registrations")
  infants <- read_feather(here("output", "rsv", "extract_infants", "dataset.arrow"))
}

patients <-
  dataset |>
  mutate(
    birth_date_late = birth_date %m+% months(1) - days(1), # last possible true birth date
    sex = as.character(sex)
  )


# 2. Prepare vaccinations table records ----

data_vax0 <-
  rsv_vax_table |>
  mutate(
    event_id = row_number(),
    flag_missing_vax_date = is.na(vax_date)
  )

denom_records_initial <- nrow(data_vax0)
denom_patients_initial <- n_distinct(data_vax0$patient_id)

data_vax <-
  data_vax0 |>
  filter(!flag_missing_vax_date) |>
  mutate(
    vax_product_raw = vax_product,
    vax_product = fct_recode(factor(vax_product, vax_product_lookup), !!!vax_product_lookup) |>
      fct_na_value_to_level("UNMAPPED"),
    phase = assign_phase(vax_date)
  )

# stop on any product name that is not in the lookup, so new products are visible
unmapped_products <- data_vax |> filter(vax_product == "UNMAPPED") |> pull(vax_product_raw) |> unique()
if (length(unmapped_products) > 0) {
  message("Unmapped product names found:")
  message(paste(unmapped_products, collapse = "\n"))
  stop("There are unmapped product names - see log for details.")
}

data_vax <-
  data_vax |>
  select(-vax_product_raw) |>
  left_join(
    patients |> select(patient_id, birth_date, birth_date_late, sex, death_date,
                       care_home_address, care_home_code_date,
                       atrisk_crd, atrisk_asthma, atrisk_immuno_disease,
                       atrisk_immuno_treatment),
    by = "patient_id"
  ) |>
  mutate(
    product_chr = as.character(vax_product),
    age = age_years(birth_date, vax_date),
    age_late = age_years(birth_date_late, vax_date),
    ageband = assign_ageband(age),
    # possible maternal record (any phase): female, possibly aged 14-50, Abrysvo or unspecified
    possible_maternal_record =
      sex == "female" &
      age_rule_met(age, age_late, maternal_age_min, maternal_age_max) &
      product_chr %in% c("abrysvo", "unspecified")
  )

# registered and alive on the vaccination date (denominators)
active_on_date <-
  data_vax |>
  select(event_id, patient_id, vax_date, death_date) |>
  inner_join(registrations, by = "patient_id", relationship = "many-to-many") |>
  filter(
    registration_start_date <= vax_date,
    is.na(deregistration_date) | deregistration_date >= vax_date
  ) |>
  filter(is.na(death_date) | death_date >= vax_date) |>
  distinct(event_id) |>
  mutate(active_on_vax_date = TRUE)

data_vax <-
  data_vax |>
  left_join(active_on_date, by = "event_id") |>
  mutate(active_on_vax_date = coalesce(active_on_vax_date, FALSE))


# 3. Construct data quality flags ----

# ---- 3.1 Impossible dates ----
data_vax <-
  data_vax |>
  mutate(
    flag_pre_licence_date = vax_date < study_dates$firstlicence_date,
    flag_pre_programme_date =
      vax_date >= study_dates$firstlicence_date & vax_date < study_dates$start_date,
    flag_future_date = vax_date > study_dates$end_date
  )

# ---- 3.2 Product flags ----
data_vax <-
  data_vax |>
  mutate(
    approval_date = as.Date(unname(approval_lookup[product_chr])),
    flag_unspecified_product = product_chr == "unspecified",
    flag_non_programme_product =
      product_chr %in% non_programme_products & vax_date >= study_dates$start_date,
    flag_before_approval = !is.na(approval_date) & vax_date < approval_date,
    # recorded age >= true age, so recorded age < 18 is truly under 18
    flag_child = !is.na(age) & age < 18 & !possible_maternal_record
  )

# ---- 3.3 Multiple vaccinations on the same day ----
same_day <-
  data_vax |>
  count(patient_id, vax_date, vax_product, name = "n_product") |>
  arrange(patient_id, vax_date, vax_product) |>
  group_by(patient_id, vax_date) |>
  summarise(
    total_records_day = sum(n_product),
    n_products_day = n(),
    product_pattern = paste0(n_product, "x ", as.character(vax_product), collapse = " --AND-- "),
    .groups = "drop"
  ) |>
  mutate(
    flag_same_day_same_product = total_records_day > 1 & n_products_day == 1,
    flag_same_day_mixed_product = total_records_day > 1 & n_products_day > 1
  )

data_vax <- data_vax |> left_join(same_day, by = c("patient_id", "vax_date"))

# ---- 3.5 Eligibility on the vaccination date ----
data_vax <-
  data_vax |>
  mutate(
    in_programme = phase %in% programme_phases,
    catchup_cohort = birth_date >= cohort_dates$catchup_dob_from &
      birth_date <= cohort_dates$catchup_dob_to,
    elig_age = case_when(
      phase == "NHS Launch" ~ age_rule_met(age, age_late, 75, 79) | catchup_cohort,
      phase == "Year two" ~ age_rule_met(age, age_late, 75, 79),
      phase %in% c("Year two, 80+ and care homes", "Year three, at-risk 65-74") ~
        age_rule_met(age, age_late, 75),
      TRUE ~ FALSE
    ),
    elig_maternal = in_programme & possible_maternal_record,
    # at-risk components are evaluated at the first RSV record from 2026-09-01
    atrisk_pattern = paste0(
      if_else(coalesce(atrisk_crd, FALSE), "crd+", ""),
      if_else(coalesce(atrisk_asthma, FALSE), "asthma+", ""),
      if_else(coalesce(atrisk_immuno_disease, FALSE), "immuno_disease+", ""),
      if_else(coalesce(atrisk_immuno_treatment, FALSE), "immuno_treatment+", "")
    ) |> str_remove("\\+$") |> na_if(""),
    elig_at_risk =
      phase == "Year three, at-risk 65-74" &
      age_rule_met(age, age_late, 65, 74) &
      !is.na(atrisk_pattern),
    elig_care_home =
      phase %in% c("Year two, 80+ and care homes", "Year three, at-risk 65-74") &
      age_rule_met(age, age_late, 18, 74) &
      (coalesce(care_home_address, FALSE) | coalesce(care_home_code_date <= vax_date, FALSE)),
    flag_not_eligible = in_programme & !(elig_age | elig_maternal | elig_at_risk | elig_care_home),
    eligibility_pattern = case_when(
      !in_programme ~ "pre_programme",
      flag_not_eligible ~ "not_eligible",
      TRUE ~ paste0(
        if_else(elig_age, "eligible_age+", ""),
        if_else(elig_maternal, "possible_maternal+", ""),
        if_else(elig_at_risk, "possible_at_risk+", ""),
        if_else(elig_care_home, "possible_care_home+", "")
      ) |> str_remove("\\+$")
    )
  )


# 4. Non-interval flags in long format ----

noninterval_flags <- c(
  "flag_pre_licence_date",
  "flag_pre_programme_date",
  "flag_future_date",
  "flag_unspecified_product",
  "flag_non_programme_product",
  "flag_before_approval",
  "flag_child",
  "flag_not_eligible",
  "flag_same_day_same_product",
  "flag_same_day_mixed_product"
)

flag_long <-
  data_vax |>
  select(event_id, patient_id, vax_date, phase, vax_product, all_of(noninterval_flags)) |>
  pivot_longer(all_of(noninterval_flags), names_to = "flag_type", values_to = "flag_value") |>
  filter(flag_value) |>
  mutate(phase = as.character(phase), vax_product = as.character(vax_product)) |>
  select(-flag_value) |>
  bind_rows(
    data_vax0 |>
      filter(flag_missing_vax_date) |>
      transmute(event_id, patient_id, vax_date, phase = NA_character_,
                vax_product = as.character(vax_product), flag_type = "flag_missing_vax_date")
  )


# 5. Summary tables: non-interval flags ----

# ---- Table 0: number of flags per record ----
make_flag_count_table(flag_long, denom_records_initial) |>
  write_table_pair(output_dirs$consistency, "00_count_record_flag_count",
                   c("n_records", "denom_records_total"))

# ---- Table 1: each flag across all records ----
flag_long |>
  make_summary_table_total("flag_type", denom_records_initial, denom_patients_initial) |>
  arrange(flag_type) |>
  write_table_pair(output_dirs$consistency, "01_count_overall_noninterval_flags",
                   c("n_records", "n_patients", "denom_records_total", "denom_patients_total"))

# ---- Table 2: phase x product x flag, with records and patients active on the vaccination date ----
denom_phase_product <-
  data_vax |>
  group_by(phase, vax_product) |>
  summarise(
    denom_records = n_distinct(event_id),
    denom_patients = n_distinct(patient_id),
    denom_records_active = n_distinct(event_id[active_on_vax_date]),
    denom_patients_active = n_distinct(patient_id[active_on_vax_date]),
    .groups = "drop"
  ) |>
  mutate(across(c(phase, vax_product), as.character))

flag_long |>
  filter(flag_type != "flag_missing_vax_date") |>
  left_join(data_vax |> select(event_id, active_on_vax_date), by = "event_id") |>
  group_by(phase, vax_product, flag_type) |>
  summarise(
    n_records = n_distinct(event_id),
    n_patients = n_distinct(patient_id),
    n_records_active = n_distinct(event_id[active_on_vax_date]),
    n_patients_active = n_distinct(patient_id[active_on_vax_date]),
    .groups = "drop"
  ) |>
  left_join(denom_phase_product, by = c("phase", "vax_product")) |>
  mutate(phase = factor(phase, levels = levels(phase_info$phase_label))) |>
  arrange(phase, vax_product, flag_type) |>
  write_table_pair(output_dirs$consistency, "02_count_phase_product_noninterval_flags",
                   c("n_records", "n_patients", "n_records_active", "n_patients_active",
                     "denom_records", "denom_patients", "denom_records_active", "denom_patients_active"))

# ---- Table 3: phase x eligibility x age band x sex ----
data_vax |>
  group_by(phase, eligibility_pattern, ageband, sex) |>
  summarise(n_records = n_distinct(event_id), n_patients = n_distinct(patient_id), .groups = "drop") |>
  group_by(phase) |>
  mutate(denom_records_phase = sum(n_records)) |>
  ungroup() |>
  arrange(phase, eligibility_pattern, ageband, sex) |>
  write_table_pair(output_dirs$eligibility, "03_count_phase_eligibility",
                   c("n_records", "n_patients", "denom_records_phase"))

# ---- Table 3b: at-risk components, records from 2026-09-01 possibly aged 65-74 ----
data_vax |>
  filter(phase == "Year three, at-risk 65-74", age_rule_met(age, age_late, 65, 74)) |>
  mutate(atrisk_pattern = coalesce(atrisk_pattern, "none")) |>
  group_by(atrisk_pattern, sex) |>
  summarise(n_records = n_distinct(event_id), n_patients = n_distinct(patient_id), .groups = "drop") |>
  mutate(denom_patients = sum(n_patients)) |>
  arrange(desc(n_patients)) |>
  write_table_pair(output_dirs$eligibility, "03b_count_atrisk_components",
                   c("n_records", "n_patients", "denom_patients"))

# ---- Table 2b: same-day mixed-product patterns by phase ----
data_vax |>
  filter(flag_same_day_mixed_product) |>
  distinct(patient_id, vax_date, phase, product_pattern) |>
  count(phase, product_pattern, name = "n_patient_days") |>
  arrange(phase, desc(n_patient_days)) |>
  write_table_pair(output_dirs$consistency, "02b_count_same_day_mixed_product_patterns",
                   "n_patient_days")


# 6. Repeat doses (section 3.4) ----
# - date level: same-day records collapsed into one vaccination date
# - pre-licence records and future dates excluded
# - group "possible_maternal" if both consecutive dates are possible maternal records

data_vax_date_level <-
  data_vax |>
  filter(!flag_pre_licence_date, !flag_future_date) |>
  group_by(patient_id, vax_date) |>
  summarise(
    phase = first(as.character(phase)),
    vax_product = if (n_distinct(product_chr) > 1) "mixed" else first(product_chr),
    possible_maternal = any(possible_maternal_record),
    .groups = "drop"
  )

data_vax_interval <-
  data_vax_date_level |>
  arrange(patient_id, vax_date) |>
  group_by(patient_id) |>
  mutate(
    prev_date = lag(vax_date),
    prev_product = lag(vax_product),
    prev_phase = lag(phase),
    prev_possible_maternal = lag(possible_maternal),
    interval_days = as.numeric(vax_date - prev_date)
  ) |>
  ungroup() |>
  filter(!is.na(interval_days)) |>
  mutate(
    interval_bin = cut(interval_days, breaks = interval_breaks, labels = interval_labels, right = FALSE),
    group = if_else(possible_maternal & prev_possible_maternal, "possible_maternal", "other"),
    flag_repeat_dose = group == "other",
    flag_repeat_same_pregnancy = group == "possible_maternal" & interval_days < same_pregnancy_days
  )

# ---- Table 4: group x interval bin ----
data_vax_interval |>
  make_interval_table("group") |>
  arrange(group, interval_bin) |>
  write_table_pair(output_dirs$repeat_dose, "04_count_repeat_doses",
                   c("n_intervals", "n_patients", "denom_intervals_group", "denom_patients_group",
                     "denom_intervals_total", "denom_patients_total"))

# ---- Table 5: previous product x current product x interval bin ----
data_vax_interval |>
  make_interval_table(c("group", "prev_product", "vax_product")) |>
  arrange(group, prev_product, vax_product, interval_bin) |>
  write_table_pair(output_dirs$repeat_dose, "05_count_repeat_product_transition",
                   c("n_intervals", "n_patients", "denom_intervals_group", "denom_patients_group",
                     "denom_intervals_total", "denom_patients_total"))

# ---- Table 5b: repeat-dose flags by phase of the later dose ----
data_vax_interval |>
  group_by(phase) |>
  summarise(
    n_flag_repeat_dose = sum(flag_repeat_dose),
    n_flag_repeat_same_pregnancy = sum(flag_repeat_same_pregnancy),
    n_intervals = n(),
    n_patients = n_distinct(patient_id),
    .groups = "drop"
  ) |>
  write_table_pair(output_dirs$repeat_dose, "05b_count_repeat_flags_phase",
                   c("n_flag_repeat_dose", "n_flag_repeat_same_pregnancy", "n_intervals", "n_patients"))


# 7. Agreement between data sources (section 3.6) ----
# Unit: person per phase. Remember, group "female_14_50" marks possible maternal records in every source (but SNOMED and dm+d records carry no product name).

source_long <-
  bind_rows(
    rsv_vax_table |> transmute(patient_id, vax_date, source = "table"),
    rsv_vax_snomed |> transmute(patient_id, vax_date, source = "snomed"),
    rsv_vax_drug |> transmute(patient_id, vax_date, source = "drug")
  ) |>
  filter(!is.na(vax_date)) |>
  distinct() |>
  left_join(patients |> select(patient_id, birth_date, birth_date_late, sex), by = "patient_id") |>
  mutate(
    phase = assign_phase(vax_date),
    age = age_years(birth_date, vax_date),
    age_late = age_years(birth_date_late, vax_date),
    group = if_else(
      sex == "female" & age_rule_met(age, age_late, maternal_age_min, maternal_age_max),
      "female_14_50", "other", missing = "other"
    )
  )

person_phase <-
  source_long |>
  arrange(patient_id, vax_date) |>
  group_by(patient_id, phase) |>
  summarise(
    group = first(group), # at the earliest record in the phase
    ageband = assign_ageband(first(age)),
    first_date = first(vax_date), # earliest record in any source
    table = any(source == "table"),
    snomed = any(source == "snomed"),
    drug = any(source == "drug"),
    table_dates = list(vax_date[source == "table"]),
    snomed_dates = list(vax_date[source == "snomed"]),
    drug_dates = list(vax_date[source == "drug"]),
    .groups = "drop"
  ) |>
  mutate(
    source_combination = case_when(
      table & !drug & !snomed ~ "table only",
      !table & !drug & snomed ~ "snomed only",
      !table & drug & !snomed ~ "drug only",
      table & !drug & snomed ~ "table + snomed",
      table & drug & !snomed ~ "table + drug",
      !table & drug & snomed ~ "snomed + drug",
      table & drug & snomed ~ "table + snomed + drug"
    )
  )

# ---- Table 6: source combinations by phase, group and age band ----
bind_rows(
  person_phase |> count(phase, group, ageband, source_combination, name = "n_persons"),
  person_phase |> count(phase, group, source_combination, name = "n_persons") |> mutate(ageband = "all")
) |>
  mutate(ageband = as.character(ageband)) |>
  group_by(phase, group, ageband) |>
  mutate(denom_persons = sum(n_persons)) |>
  ungroup() |>
  arrange(phase, group, ageband, source_combination) |>
  write_table_pair(output_dirs$sources, "06_table_rsv_sources", c("n_persons", "denom_persons"))

# ---- Table 6b: UpSet counts ----
person_phase |>
  count(phase, group, table, snomed, drug, name = "n_persons") |>
  write_table_pair(output_dirs$sources, "06b_upset_counts_phase", "n_persons")

# ---- Table 7: date agreement between the vaccinations table and each other source ----
date_agreement <-
  person_phase |>
  mutate(
    diff_table_snomed = map2_dbl(table_dates, snomed_dates, min_abs_date_diff),
    diff_table_drug = map2_dbl(table_dates, drug_dates, min_abs_date_diff)
  ) |>
  select(patient_id, phase, group, diff_table_snomed, diff_table_drug) |>
  pivot_longer(starts_with("diff_"), names_to = "comparison", values_to = "diff_days",
               names_prefix = "diff_") |>
  filter(!is.na(diff_days)) |>
  mutate(diff_bin = cut(diff_days, breaks = datediff_breaks, labels = datediff_labels))

date_agreement |>
  count(phase, group, comparison, diff_bin, name = "n_persons") |>
  group_by(phase, group, comparison) |>
  mutate(denom_persons = sum(n_persons)) |>
  ungroup() |>
  arrange(phase, group, comparison, diff_bin) |>
  write_table_pair(output_dirs$sources, "07_table_date_agreement", c("n_persons", "denom_persons"))

# ---- Table 8: weekly counts by source ----
source_long |>
  filter(vax_date >= study_dates$firstlicence_date, vax_date <= study_dates$end_date) |>
  mutate(week_start = floor_date(vax_date, "week", week_start = 1)) |>
  count(week_start, source, group, name = "n_records") |>
  arrange(week_start, source, group) |>
  write_table_pair(output_dirs$sources, "08_table_vax_by_week_source", "n_records")

# ---- Table 8b: monthly source combinations, female 14-50 vs other ----
# Unit: person per phase, dated by its earliest record in any source.
# Tests whether maternity doses reach the vaccinations table, before and after the RAVS feed into GP records was due (ravs_feed_due_date).
person_phase |>
  filter(first_date >= study_dates$firstlicence_date, first_date <= study_dates$end_date) |>
  mutate(
    month = floor_date(first_date, "month"),
    ravs_period = case_when(
      month < floor_date(ravs_feed_due_date, "month") ~ "before_due_month",
      month == floor_date(ravs_feed_due_date, "month") ~ "due_month",
      TRUE ~ "after_due_month"
    )
  ) |>
  count(month, ravs_period, group, source_combination, name = "n_persons") |>
  group_by(month, group) |>
  mutate(denom_persons = sum(n_persons)) |>
  ungroup() |>
  arrange(month, group, source_combination) |>
  write_table_pair(output_dirs$sources, "08b_table_sources_by_month", c("n_persons", "denom_persons"))

# ---- Table 12: pregnancy code (PREG_COD) around doses in women aged 14-50 ----
# pregnancy_context: a PREG_COD code within pregnancy_window_days before (incl. the dose date) and/or after the dose

# (a) vaccinations table records, by phase and product
maternal_age_records <-
  data_vax |>
  filter(sex == "female", age_rule_met(age, age_late, maternal_age_min, maternal_age_max))

maternal_age_records |>
  left_join(
    add_pregnancy_context(maternal_age_records, pregnancy_codes, keys = "event_id"),
    by = "event_id"
  ) |>
  group_by(phase, vax_product, pregnancy_context) |>
  summarise(n_records = n_distinct(event_id), n_patients = n_distinct(patient_id), .groups = "drop") |>
  group_by(phase, vax_product) |>
  mutate(denom_records = sum(n_records)) |>
  ungroup() |>
  arrange(phase, vax_product, pregnancy_context) |>
  write_table_pair(output_dirs$eligibility, "12a_count_maternal_age_pregnancy_code",
                   c("n_records", "n_patients", "denom_records"))

# (b) person-phases with any record in any source, by source combination
#     (context from any record of the person-phase)
person_phase_pregnancy <-
  source_long |>
  semi_join(person_phase |> filter(group == "female_14_50"), by = c("patient_id", "phase")) |>
  add_pregnancy_context(pregnancy_codes, keys = c("patient_id", "phase"))

person_phase |>
  filter(group == "female_14_50") |>
  left_join(person_phase_pregnancy |> select(patient_id, phase, pregnancy_context),
            by = c("patient_id", "phase")) |>
  count(phase, source_combination, pregnancy_context, name = "n_persons") |>
  group_by(phase, source_combination) |>
  mutate(denom_persons = sum(n_persons)) |>
  ungroup() |>
  arrange(phase, source_combination, pregnancy_context) |>
  write_table_pair(output_dirs$sources, "12b_table_sources_pregnancy_code", c("n_persons", "denom_persons"))

# ---- Table 13: interim crude mother-infant linkage check (parents table) ----
# Unit: female 14-50 person-phase, dated by its earliest record in any source, from the first licence (infants are extracted from 2023-07-01).
# Linked infant: mother_id == patient_id. Both DOB and dose are compared at month level (DOB is the 1st of the month).
# Nearest infant born from infant_months_before months before to infant_months_after months after the dose month.
# Vaccinated women only: no unvaccinated comparison until the OpenPregnosis pregnancy episodes are available!
month_index <- function(d) year(d) * 12 + month(d)

maternal_person_phase <-
  person_phase |>
  filter(group == "female_14_50", first_date >= study_dates$firstlicence_date,
         first_date <= study_dates$end_date) |>
  select(patient_id, phase, first_date, source_combination) |>
  left_join(person_phase_pregnancy |> select(patient_id, phase, pregnancy_context),
            by = c("patient_id", "phase")) |>
  mutate(
    # births up to infant_months_after after the dose month are observable
    full_followup = month_index(first_date) + infant_months_after <= month_index(study_dates$end_date)
  )

nearest_infant <-
  maternal_person_phase |>
  select(patient_id, phase, first_date) |>
  inner_join(infants |> select(mother_id, infant_birth_date = birth_date),
             by = c("patient_id" = "mother_id"), relationship = "many-to-many") |>
  mutate(months_to_birth = month_index(infant_birth_date) - month_index(first_date)) |>
  filter(months_to_birth >= -infant_months_before, months_to_birth <= infant_months_after) |>
  # prefer births on or after the dose month, then the nearest
  arrange(patient_id, phase, months_to_birth < 0, abs(months_to_birth)) |>
  distinct(patient_id, phase, .keep_all = TRUE) |>
  select(patient_id, phase, months_to_birth)

infant_link <-
  maternal_person_phase |>
  left_join(nearest_infant, by = c("patient_id", "phase")) |>
  mutate(
    infant_birth = case_when(
      is.na(months_to_birth) ~ "none",
      months_to_birth < 0 ~ paste0("born_", infant_months_before, "-1_months_before"),
      TRUE ~ paste0("month_", months_to_birth)
    ),
    linked = infant_birth != "none" & !str_detect(infant_birth, "before")
  )

# (a) month of birth after the dose, by phase and pregnancy context
infant_link |>
  count(phase, full_followup, pregnancy_context, infant_birth, name = "n_persons") |>
  group_by(phase, full_followup, pregnancy_context) |>
  mutate(denom_persons = sum(n_persons)) |>
  ungroup() |>
  arrange(phase, full_followup, pregnancy_context, infant_birth) |>
  write_table_pair(output_dirs$linkage, "13a_count_maternal_infant_link", c("n_persons", "denom_persons"))

# (b) linked infant (born in the dose month to infant_months_after later) by source combination
infant_link |>
  count(phase, full_followup, source_combination, linked, name = "n_persons") |>
  group_by(phase, full_followup, source_combination) |>
  mutate(denom_persons = sum(n_persons)) |>
  ungroup() |>
  arrange(phase, full_followup, source_combination, linked) |>
  write_table_pair(output_dirs$linkage, "13b_count_maternal_infant_link_sources", c("n_persons", "denom_persons"))

# ---- Table 9: SNOMED CT code mix by source combination ----
rsv_vax_snomed |>
  filter(!is.na(vax_date)) |>
  mutate(phase = assign_phase(vax_date)) |>
  left_join(person_phase |> select(patient_id, phase, group, source_combination),
            by = c("patient_id", "phase")) |>
  count(phase, group, source_combination, vax_snomed, name = "n_records") |>
  group_by(phase, group, source_combination) |>
  mutate(denom_records = sum(n_records)) |>
  ungroup() |>
  arrange(phase, group, source_combination, vax_snomed) |>
  write_table_pair(output_dirs$sources, "09_table_snomed_code_mix", c("n_records", "denom_records"))

# ---- Table 10: declined or contraindicated codes on or after a vaccination date ----
contraindicated_codes <-
  read_csv(here("codelists", "nhsd-primary-care-domain-refsets-rsvcon_cod.csv"),
           col_types = cols(code = "c", .default = "c"))$code
decline_type <- function(code) {
  if_else(code %in% contraindicated_codes, "contraindicated", "declined")
}

first_vax_phase <-
  source_long |>
  group_by(patient_id) |>
  slice_min(vax_date, n = 1, with_ties = FALSE) |>
  ungroup() |>
  select(patient_id, first_vax_date = vax_date, phase, group)

conflicts <-
  rsv_decline_contra |>
  filter(!is.na(event_date)) |>
  mutate(code_type = decline_type(as.character(event_snomed))) |>
  inner_join(first_vax_phase, by = "patient_id") |>
  mutate(timing = if_else(event_date >= first_vax_date, "on_or_after_vaccination", "before_vaccination")) |>
  distinct(patient_id, phase, group, code_type, timing)

conflicts |>
  count(phase, group, code_type, timing, name = "n_patients") |>
  left_join(
    first_vax_phase |> count(phase, group, name = "denom_patients_vaccinated"),
    by = c("phase", "group")
  ) |>
  arrange(phase, group, code_type, timing) |>
  write_table_pair(output_dirs$sources, "10_table_decline_contra_conflicts",
                   c("n_patients", "denom_patients_vaccinated"))

# ---- Table 11: first RSV record in any source by phase, region and IMD quintile ----
first_vax_phase |>
  left_join(patients |> select(patient_id, birth_date, region, imd_quintile), by = "patient_id") |>
  mutate(ageband = assign_ageband(age_years(birth_date, first_vax_date))) |>
  {\(d) bind_rows(
    d |> count(phase, group, ageband, stratum = coalesce(as.character(imd_quintile), "unknown"),
               name = "n_patients") |> mutate(stratum_type = "imd_quintile"),
    d |> count(phase, group, ageband, stratum = coalesce(as.character(region), "unknown"),
               name = "n_patients") |> mutate(stratum_type = "region")
  )}() |>
  relocate(stratum_type, .before = stratum) |>
  arrange(stratum_type, phase, group, ageband, stratum) |>
  write_table_pair(output_dirs$sources, "11_count_first_dose_imd_region", "n_patients")

message("RSV data quality tables written to ", output_dir)
