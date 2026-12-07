###
# Purpose: Extract event-level RSV vaccination records from three sources:
# - vaccinations table (target disease HUMAN RESPIRATORY SYNCYTIAL VIRUS)
# - clinical_events (RSVADMIN_COD)
# - medications (RSV vaccine dm+d codes)
# plus RSV vaccination declined/contraindicated codes, GP registrations and patient-level context for eligibility on the vaccination date
# Population: anyone with an RSV vaccine record in any source, at any age.
# Definitions see analysis/rsv/rsv_report.md
###

from ehrql import (
    case,
    claim_permissions,
    create_dataset,
    days,
    minimum_of,
    when,
)
from ehrql.tables.tpp import (
    addresses,
    clinical_events,
    medications,
    ons_deaths,
    patients,
    practice_registrations,
    vaccinations,
)

from analysis import codelists

# RSV vaccination records ----

## Vaccinations table
rsv_vax_table = (
    vaccinations
    .where(vaccinations.target_disease.is_in(["HUMAN RESPIRATORY SYNCYTIAL VIRUS"]))
    .sort_by(vaccinations.date)
)

## Clinical events (SNOMED CT)
rsv_vax_snomed = (
    clinical_events
    .where(clinical_events.snomedct_code.is_in(codelists.rsv_vac_snomed))
    .sort_by(clinical_events.date)
)

## Medications (dm+d)
rsv_vax_drug = (
    medications
    .where(medications.dmd_code.is_in(codelists.rsv_vac_drug))
    .sort_by(medications.date)
)

## Declined or contraindicated (SNOMED CT)
rsv_decline_contra = (
    clinical_events
    .where(
        clinical_events.snomedct_code.is_in(
            codelists.rsv_declined_snomed + codelists.rsv_contraindicated_snomed
        )
    )
    .sort_by(clinical_events.date)
)

## Pregnancy codes (PREG_COD) in women, to check for pregnancy context around
## each dose. From 2022-10-01: 280 days before the first possible licensed dose.
pregnancy_codes = (
    clinical_events
    .where(clinical_events.snomedct_code.is_in(codelists.pregnancy_snomed))
    .where(clinical_events.date.is_on_or_after("2022-10-01"))
    .where(patients.sex == "female")
    .sort_by(clinical_events.date)
)

## All GP registration periods (to define registered on the vaccination date)
registration_periods = practice_registrations.sort_by(practice_registrations.start_date)


# Initialise dataset ----
dataset = create_dataset()
dataset.configure_dummy_data(population_size=1000)

dataset.define_population(
    rsv_vax_table.exists_for_patient()
    | rsv_vax_snomed.exists_for_patient()
    | rsv_vax_drug.exists_for_patient()
)

# Patient-level context ----
# Anchored at the first RSV record in any source: one lifetime dose for older adults, so the first record is the relevant one
first_rsv_date = minimum_of(
    rsv_vax_table.date.minimum_for_patient(),
    rsv_vax_snomed.date.minimum_for_patient(),
    rsv_vax_drug.date.minimum_for_patient(),
)
dataset.first_rsv_date = first_rsv_date

dataset.birth_date = patients.date_of_birth
dataset.sex = patients.sex
dataset.death_date = ons_deaths.date.when_null_then(patients.date_of_death)

registration_first = practice_registrations.for_patient_on(first_rsv_date)
dataset.region = registration_first.practice_nuts1_region_name

address_first = addresses.for_patient_on(first_rsv_date)
imd_rounded = address_first.imd_rounded
max_imd = 32844
dataset.imd_quintile = case(
    when((imd_rounded >= 0) & (imd_rounded <= int(max_imd * 1 / 5))).then(1),
    when(imd_rounded <= int(max_imd * 2 / 5)).then(2),
    when(imd_rounded <= int(max_imd * 3 / 5)).then(3),
    when(imd_rounded <= int(max_imd * 4 / 5)).then(4),
    when(imd_rounded <= max_imd).then(5),
)

# care home on the first RSV date: address match or a care home code
dataset.care_home_address = (
    address_first.care_home_is_potential_match
    | address_first.care_home_requires_nursing
    | address_first.care_home_does_not_require_nursing
).when_null_then(False)
dataset.care_home_code_date = (
    clinical_events
    .where(clinical_events.snomedct_code.is_in(codelists.carehome_snomed))
    .where(clinical_events.date.is_on_or_before(first_rsv_date))
    .sort_by(clinical_events.date)
    .last_for_patient()
    .date
)

# at-risk 65-74 (eligible from 2026-09-01) ----
# See own definition of at-risk clusters from the Green Book (to be reviewed), anchored at the first RSV record in any source on or after 2026-09-01 (the first dose that could be an at-risk programme dose).
atrisk_phase_start = "2026-09-01"
atrisk_anchor = minimum_of(
    rsv_vax_table.where(rsv_vax_table.date.is_on_or_after(atrisk_phase_start)).date.minimum_for_patient(),
    rsv_vax_snomed.where(rsv_vax_snomed.date.is_on_or_after(atrisk_phase_start)).date.minimum_for_patient(),
    rsv_vax_drug.where(rsv_vax_drug.date.is_on_or_after(atrisk_phase_start)).date.minimum_for_patient(),
)
dataset.atrisk_anchor_date = atrisk_anchor


def last_code_date(codelist):
    """Latest clinical code on or before the anchor"""
    return (
        clinical_events
        .where(clinical_events.snomedct_code.is_in(codelist))
        .where(clinical_events.date.is_on_or_before(atrisk_anchor))
        .date.maximum_for_patient()
    )


def code_within(codelist, n_days):
    """Any clinical code in the n_days up to and including the anchor"""
    return (
        clinical_events
        .where(clinical_events.snomedct_code.is_in(codelist))
        .where(clinical_events.date.is_on_or_between(atrisk_anchor - days(n_days), atrisk_anchor))
        .exists_for_patient()
    )


def drug_within(codelist, n_days):
    """Any prescription in the n_days up to and including the anchor"""
    return (
        medications
        .where(medications.dmd_code.is_in(codelist))
        .where(medications.date.is_on_or_between(atrisk_anchor - days(n_days), atrisk_anchor))
        .exists_for_patient()
    )


# chronic respiratory disease: any code ever
dataset.atrisk_crd = last_code_date(codelists.crd_snomed).is_not_null()

# poorly controlled asthma: asthma diagnosis not resolved since, and an inhaled corticosteroid prescription in the last 12 months or an emergency asthma admission code in the last 24 months
asthma_last = last_code_date(codelists.asthma_snomed)
asthma_resolved_last = last_code_date(codelists.asthma_resolved_snomed)
asthma_active = asthma_last.is_not_null() & (
    asthma_resolved_last.is_null() | (asthma_last > asthma_resolved_last)
)
dataset.atrisk_asthma = (
    asthma_active
    & (
        drug_within(codelists.asthma_ics_drug, 365)
        | code_within(codelists.asthma_admission_snomed, 730)
    )
).when_null_then(False)

# immunosuppression due to disease: persisting code not resolved since
immuno_last = last_code_date(codelists.immunosuppression_snomed)
immuno_resolved_last = last_code_date(codelists.immunosuppression_resolved_snomed)
dataset.atrisk_immuno_disease = (
    immuno_last.is_not_null()
    & (immuno_resolved_last.is_null() | (immuno_last > immuno_resolved_last))
).when_null_then(False)

# immunosuppression due to treatment or time-limited: procedure code or immunosuppressant prescription in the last 6 months, or an expiring immunosuppression code in the last 12 months
dataset.atrisk_immuno_treatment = (
    code_within(codelists.immunosuppression_procedure_snomed, 183)
    | drug_within(codelists.immunosuppression_drug, 183)
    | code_within(codelists.immunosuppression_temporary_snomed, 365)
)

# Event-level tables ----
claim_permissions("event_level_data")

dataset.add_event_table(
    "rsv_vax_table",
    vax_date=rsv_vax_table.date,
    vax_product=rsv_vax_table.product_name,
)

dataset.add_event_table(
    "rsv_vax_snomed",
    vax_date=rsv_vax_snomed.date,
    vax_snomed=rsv_vax_snomed.snomedct_code,
)

dataset.add_event_table(
    "rsv_vax_drug",
    vax_date=rsv_vax_drug.date,
    vax_dmd=rsv_vax_drug.dmd_code,
)

dataset.add_event_table(
    "rsv_decline_contra",
    event_date=rsv_decline_contra.date,
    event_snomed=rsv_decline_contra.snomedct_code,
)

dataset.add_event_table(
    "pregnancy_codes",
    event_date=pregnancy_codes.date,
)

dataset.add_event_table(
    "registrations",
    registration_start_date=registration_periods.start_date,
    deregistration_date=registration_periods.end_date,
)
