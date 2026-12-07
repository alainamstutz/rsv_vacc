# Descriptive Data Quality Assessment of RSV Vaccination Records

The structure of this report mirrors `analysis/covid/covid_report.md` in [opensafely/vaccines-data-quality](https://github.com/opensafely/vaccines-data-quality).

## 1. Aims

- Describe RSV vaccination records in OpenSAFELY-TPP at the event level
- Flag and quantify recording issues in dates, products, eligibility, same-day records, dose repeats (as far as applicable) and agreement between data sources

------------------------------------------------------------------------

## 2. Overview of Data Quality Framework

Six domains will be assessed:

1.  Impossible dates
2.  Non-routine NHS programme products
3.  Multiple vaccinations recorded on the same day
4.  Repeat doses (every pregnancy, other repeats)
5.  Eligibility on the vaccination date
6.  Agreement between data sources

- All issues are flagged and quantified
- Differences to the COVID-19 and flu vaccine data quality work (I think):
  - Year-round programme, so, no campaigns
  - One lifetime dose for older adults and other at-risk groups, one dose per/in every pregnancy
  - Eligibility widened on 2026-04-01 and again on 2026-09-01.
  - Maternity vaccinations reach GP records through the Record a Vaccination Service (RAVS)

The main policy source: The Green Book: <https://www.gov.uk/government/publications/respiratory-syncytial-virus-the-green-book>

------------------------------------------------------------------------

## 3. Definitions of Flags

Before constructing any flags:

- Records with missing vaccination dates (`vax_date`) are excluded
- Raw product names are harmonised using `vax_product_lookup`
- Programme phases are assigned from `vax_date` using `phase_info`, see below table with all programme phase info/dates
- Possible maternal record: female aged 14-50 on `vax_date` (using the preg algo at a later stage), with product Abrysvo or unspecified. Arexvy and mRESVIA have no pregnancy indication and are not licensed under 18.

#### Data sources

| Source | Selection |
|---|---|
| [`vaccinations`](https://docs.opensafely.org/ehrql/reference/schemas/tpp/#vaccinations) and [reference table](https://reports.opensafely.org/reports/opensafely-tpp-database-reference-values/#VaccinationReference-Table) | Target disease (column name: VaccinationContent) ==`"HUMAN RESPIRATORY SYNCYTIAL VIRUS"` |
| [`clinical_events`](https://docs.opensafely.org/ehrql/reference/schemas/tpp/#clinical_events) | [RSVADMIN_COD](https://www.opencodelists.org/codelist/nhsd-primary-care-domain-refsets/rsvadmin_cod/20260630/) (2 codes) |
| [`medications`](https://docs.opensafely.org/ehrql/reference/schemas/tpp/#medications) | No NHS drug refset for RSV vaccines. RSV rows (BNF code `1404000AW*`) of [BNF chapter 14 dm+d](https://www.opencodelists.org/codelist/opensafely/bnf-chapter-14-immunological-products-and-vaccines-dmd/32a6ff78/), version 32a6ff78 (same 4 RSV rows as 59ae8754): 2 VMPs (recombinant adjuvanted = Arexvy; bivalent recombinant = Abrysvo) and 2 AMPs (Arexvy, Abrysvo). No mRESVIA yet. |
| [`clinical_events`](https://docs.opensafely.org/ehrql/reference/schemas/tpp/#clinical_events) | Declined/contraindicated: [RSVDEC_COD](https://www.opencodelists.org/codelist/nhsd-primary-care-domain-refsets/rsvdec_cod/20260630/), [RSVCON_COD](https://www.opencodelists.org/codelist/nhsd-primary-care-domain-refsets/rsvcon_cod/20260630/) (1 code each) |
| [`clinical_events`](https://docs.opensafely.org/ehrql/reference/schemas/tpp/#clinical_events) | Care home: [CAREHOME_COD](https://www.opencodelists.org/codelist/nhsd-primary-care-domain-refsets/carehome_cod/20260630/) |
| `clinical_events`, `medications` | At-risk 65-74 (own definition, see 3.5), all release 20260630: [CRDATRISK1_COD](https://www.opencodelists.org/codelist/nhsd-primary-care-domain-refsets/crdatrisk1_cod/20260630/); asthma [AST_COD](https://www.opencodelists.org/codelist/nhsd-primary-care-domain-refsets/ast_cod/20260630/), [ASTRES_COD](https://www.opencodelists.org/codelist/nhsd-primary-care-domain-refsets/astres_cod/20260630/), [ASTADMSN_COD](https://www.opencodelists.org/codelist/nhsd-primary-care-domain-refsets/astadmsn_cod/20260630/), [ASTTRTATRISK1_COD](https://www.opencodelists.org/codelist/nhs-drug-refsets/asttrtatrisk1_cod/20260630/) (drug); immunosuppression [IMATRISK1_COD](https://www.opencodelists.org/codelist/nhsd-primary-care-domain-refsets/imatrisk1_cod/20260630/), [IMRESATRISK1_COD](https://www.opencodelists.org/codelist/nhsd-primary-care-domain-refsets/imresatrisk1_cod/20260630/), [IMTRTATRISK1_COD](https://www.opencodelists.org/codelist/nhsd-primary-care-domain-refsets/imtrtatrisk1_cod/20260630/), [IMTEMP_COD](https://www.opencodelists.org/codelist/nhsd-primary-care-domain-refsets/imtemp_cod/20260630/), [EPPMISCIMMDRUG_COD](https://www.opencodelists.org/codelist/nhs-drug-refsets/eppmiscimmdrug_cod/20260630/) and [IMMORGTRANSPDRUG_COD](https://www.opencodelists.org/codelist/nhs-drug-refsets/immorgtranspdrug_cod/20260630/) (drugs) |
| [`clinical_events`](https://docs.opensafely.org/ehrql/reference/schemas/tpp/#clinical_events) | Pregnancy context, females only, from 2022-10-01: [PREG_COD](https://www.opencodelists.org/codelist/nhsd-primary-care-domain-refsets/preg_cod/20260630/) (see 5.4) |
| [`parents`](https://docs.opensafely.org/ehrql/reference/schemas/tpp/#parents), `patients` | Infants born from 2023-07-01 with a valid `mother_id` (separate extract, see 5.5) |
| `addresses` | Care home (address matching), IMD quintile, at the first RSV record |
| `practice_registrations`, `ons_deaths` | Registered and alive on the vaccination date; region at the first RSV record |

- Record-level flags (3.1-3.5) use the vaccinations table, the only source with a product name. Section 3.6 compares all three sources.
- Patient-level context (care home, region, IMD) is taken at the first RSV record in any source (one lifetime dose for older adults).

#### Programme phases

| phase_label | phase_start_date | NHS programme: older adults | NHS programme: pregnancy | Outside the NHS programme |
|---|---|---|---|---|
| Pre-licence | 1900-01-01 | None | None | No licensed product. Trial products only. |
| Pre-programme | 2023-07-10 | None | None | - Arexvy from 2023-07-10 (approval date source see below)<br>- Abrysvo from 2023-11-29 (approval date source see below) |
| Launch | 2024-09-01 | Abrysvo for:<br>- routine cohort, from the 75th birthday<br>- catch-up cohort, all year, including those turning 80 | Abrysvo from week 28, every pregnancy | - Abrysvo, Arexvy<br>- mRESVIA from 2025-02-28 (approval date source see below)<br>(only Abrysvo licensed for pregnancy) |
| Year two | 2025-09-01 | Abrysvo for:<br>- routine cohort, from the 75th birthday<br>- catch-up cohort, until the 80th birthday | Abrysvo from week 28, every pregnancy | Abrysvo, Arexvy, mRESVIA<br>(only Abrysvo licensed for pregnancy) |
| Year two, adding 80+ and care homes | 2026-04-01 | Abrysvo for:<br>- everyone aged 75+, no upper age limit<br>- adult residents of care homes for older adults, any age | Abrysvo from week 28, every pregnancy | Abrysvo, Arexvy, mRESVIA<br>(only Abrysvo licensed for pregnancy) |
| Year three, adding at-risk 65-74y | 2026-09-01 | Abrysvo for:<br>- everyone aged 75+ and care home residents, as above<br>- aged 65-74 with chronic respiratory disease or immunosuppression | Abrysvo from week 28, every pregnancy | Abrysvo, Arexvy, mRESVIA<br>(only Abrysvo licensed for pregnancy) |

- Each phase ends the day before the next starts. The last phase ends at `end_date`.
- **Routine cohort:** turning 75 on or after 2024-09-01, i.e. born September 1949 or later.
- **Catch-up cohort:** aged 75-79 on 2024-08-31, i.e. born September 1944 to August 1949.
- From 2026-04-01 the upper age limit is removed
- **Licences/Indication (Green Book, June 2026):** Abrysvo for pregnancy and for adults 60+ or 18-59 at increased risk. Arexvy for adults 60+ or 50-59 at increased risk. mRESVIA for adults 60+ or 18-59 at increased risk. Only Abrysvo is licensed in pregnancy (weeks 28-36)!

------------------------------------------------------------------------

### 3.1 Impossible Dates

#### A. Pre-licence date

- **Definition:** `vax_date < 2023-07-10`, the first UK licence of an RSV vaccine.
- **Interpretation:** Error or trial participation

#### B. Pre-programme date

- **Definition:** `2023-07-10 <= vax_date < 2024-09-01`
- **Interpretation:** Private vaccination or trial participation.

------------------------------------------------------------------------

### 3.2 Product Mismatches

#### Product lookup and approval dates

| code | TPP `product_name` | UK approval | website |
|---|---|---|---|
| abrysvo | Abrysvo vaccine powder and solvent for solution for injection 0.5ml vials (Pfizer) | 2023-11-29 | [news blog](https://pmlive.com/pharma_news/pfizers_rsv_vaccine_granted_mhra_approval_to_protect_infants_and_older_adults_1504343) (exact date a bit unsure) |
| arexvy | Arexvy vaccine inj 0.5ml vials (GlaxoSmithKline UK Ltd) | 2023-07-10 | [GSK](https://www.gsk.com/en-gb/media/press-releases/medicines-and-healthcare-products-regulatory-agency-authorises-gsk-s-arexvy-the-first-respiratory-syncytial-virus-rsv-vaccine-for-older-adults/) press release |
| mresvia | ??? (not in TPP [reference table](https://reports.opensafely.org/reports/opensafely-tpp-database-reference-values/#VaccinationReference-Table), checked 2026-12-07; the pipeline stops on any unmapped product name) | 2025-02-28 | [Moderna](https://www.accessnewswire.com/newsroom/en/healthcare-and-pharmaceutical/moderna-receives-medicines-and-healthcare-products-regulatory-agency-m-993322) press release |
| unspecified | Respiratory Syncytial Virus (RSV) vaccine | n/a | TPP [reference table](https://reports.opensafely.org/reports/opensafely-tpp-database-reference-values/#VaccinationReference-Table) |

#### Product flags

| Flag | Definition | Interpretation |
|---|---|---|
| Unspecified product | `vax_product == "unspecified"` | Incomplete coding, possibly from an external source (e.g. maternity or pharmacy records?). May still be a programme vaccine, most likely Abrysvo? |
| Non-NHS programme product | arexvy or mresvia from 2024-09-01 | Vaccine given outside the programme, or product miscoded. Still counts as an RSV vaccination. |
| Before approval | `vax_date` before the product's UK approval date | Error or trial participation |
| Child | Age under 18 on `vax_date`, unless a possible maternal record | Administration error, or an infant antibody recorded as a vaccine? Arexvy and mRESVIA under 18 are always flagged, Abrysvo could indicate pregnancy? |

------------------------------------------------------------------------

### 3.3 Multiple Vaccinations on the Same Day

Grouped by `patient_id`, `vax_date` and `vax_product` (or not), as in the COVID-19 report

#### A. Same-day same-product

- **Definition:** Same patient, date and product, multiple entries
- **Interpretation:** Highly likely duplicate

#### B. Same-day mixed-product

- **Definition:** Same patient and date, different RSV products, for example abrysvo and "unspecified".

- **Interpretation:** Likely one dose recorded through two routes, such as the maternity (via RAVS) and a GP entry.

- Same-day vaccines against other diseases (flu, COVID-19, pertussis) are not flagged.

------------------------------------------------------------------------

### 3.4 Repeat Doses

- **Older adults and other eligible adults, including the immunosuppressed:** one dose only. The Green Book says revaccination is not currently recommended, so any second RSV record is flagged (`flag_repeat_dose`).
- **Possible maternal records:** one dose per pregnancy, so a second dose is expected only in a later pregnancy. Two records less than 180 days apart cannot be separate pregnancies and are flagged (`flag_repeat_same_pregnancy`).
- Only records on different days are compared. Same-day records are handled in 3.3 (deduplicated)
- Pre-licence and future-dated records are excluded. A pair counts as possible maternal if both dates are possible maternal records.
- Intervals reported in 3 bins of 1-27, 28-179 and 180+ days. Short intervals suggest one dose recorded twice with different dates. Longer ones rather suggest a real second dose, e.g. private then NHS?

------------------------------------------------------------------------

### 3.5 Eligibility on the Vaccination Date

| eligibility_status | Definition |
|---|---|
| eligible_age | Age rule for the phase met (see above) |
| possible_maternal | Possible maternal record, just based on female aged 14-50y (more complex stuff re preg algo for later) |
| possible_at_risk | Aged 65-74 from 2026-09-01, and chronic respiratory disease (including poorly controlled asthma) or immunosuppression due to disease or treatment (see below) |
| possible_care_home | Aged 18-74 from 2026-04-01 and a care home code (or address matching) |
| not_eligible | None of the above |

- One person can fulfill several eligibility criteria. Table 3 reports the combination (e.g. `possible_maternal+possible_care_home`). Records before 2024-09-01 are `pre_programme`.
- **Date of birth tolerance:** OpenSAFELY sets every date of birth to the 1st of the month, so the true age lies between the age from the 1st and from the last day of the birth month. An age rule counts == met, if any date of birth within the birth month meets it. Cohort membership by date of birth (routine, catch-up) is exact.
- Launch: aged 75-79, or catch-up cohort (born 1944-09 to 1949-08). Year two: aged 75-79. From 2026-04-01: aged 75+.
- Care home: care home address or CAREHOME_COD code on or before the first RSV record. Provisional.

#### At-risk 65-74 (from 2026-09-01)

- **Official definition** ([Annexe A](https://www.gov.uk/government/publications/rsv-vaccination-expansion-of-eligibility-to-older-adults-in-certain-clinical-risk-groups/annexe-adetailed-information-guidance-and-resources-for-healthcare-professionals), 1 July 2026, from JCVI advice of 18 March 2026): aged 65-74 with (1) chronic respiratory disease, including poorly controlled asthma, COPD (incl. chronic bronchitis and emphysema), bronchiectasis, cystic fibrosis, interstitial lung fibrosis, pneumoconiosis and bronchopulmonary dysplasia; or (2) immunosuppression due to disease or treatment. NHS England contractual guidance: "not including well controlled asthma". First offer from the 65th birthday, or from when the condition starts.
- **Our definition**, evaluated at the first RSV record in any source on or after 2026-09-01 (the anchor). Components are reported separately (`count_atrisk_components.csv`):

| Component | Definition |
|---|---|
| `crd` | Any CRDATRISK1_COD code on or before the anchor |
| `asthma` (poorly controlled) | Latest AST_COD on or before the anchor and after any ASTRES_COD (asthma resolved), AND an inhaled corticosteroid prescription (ASTTRTATRISK1_COD) in the 365 days up to the anchor OR an emergency asthma admission code (ASTADMSN_COD) in the 730 days up to the anchor |
| `immuno_disease` | Latest IMATRISK1_COD on or before the anchor and after any IMRESATRISK1_COD (immunosuppression resolved) |
| `immuno_treatment` | IMTRTATRISK1_COD procedure or systemic immunosuppressant prescription in the 183 days up to the anchor, OR an IMTEMP_COD (expiring) code in the 365 days up to the anchor |

- Immunosuppressant drugs: EPPMISCIMMDRUG_COD and IMMORGTRANSPDRUG_COD, without drugs that are not immunosuppressive at usual doses (hydroxychloroquine, sulfasalazine, mesalazine, penicillamine, and their brands). Immunoglobulin replacement is kept as a marker of immunodeficiency.
- Limitations: the ICS criterion also probably catches well-controlled asthma on maintenance inhalers, and the time windows are somehow a bit arbitrary. Oral steroid courses are not used.

- **Interpretation if 'not eligible':** Private vaccination, misdated record, missing eligibility coding, ...?

------------------------------------------------------------------------

### 3.6 Agreement Between Data Sources

Follows the flu pipeline:

- **Sources:** vaccinations table, clinical events (RSVADMIN_COD), medications (RSV dm+d).
- **Unit:** person per phase.
- **Source combinations:** table, snomed and drug, alone or in any combination.
- **Date agreement:** exact-day agreement between the vaccinations table and each other source. Differences binned as 0, 1-3, 4-7, 8-14 and 15+ days
- **Declined or contraindicated codes:** [RSVDEC_COD](https://www.opencodelists.org/codelist/nhsd-primary-care-domain-refsets/rsvdec_cod/20260630/) or [RSVCON_COD](https://www.opencodelists.org/codelist/nhsd-primary-care-domain-refsets/rsvcon_cod/20260630/) on or after a vaccination date counted as conflicts and added as separate flag
- **Group:** SNOMED and dm+d records have no product, so the source comparison stratifies by `female_14_50` (possible maternal) vs `other`, taken at the earliest record of the person-phase.

#### GP business rules re recording

From the NHS England RSV business rules v3.0 (adults, SR RSV 26/28, version date 2026-04-01, read 2026-12-07):

- **Payment count RSV003:** monthly count of registered patients whose **earliest** RSVADMIN_COD vaccination was **given by the GP practice** in the past month, at age **56 or over**. Doses before the payment period start are rejected.
- **SNOMED is the payment source.** Practices are paid on RSVADMIN_COD, so older-adult GP doses should appear reliably in `clinical_events`.
- **Only the first dose is paid.** A second RSV record is not paid (for now).
- **Maternal doses are not covered by RSV003.** A dose given in a GP practice to a pregnant woman under 56 is not counted for payment under this ruleset. So there is less financial pressure to code maternal doses with RSVADMIN_COD => check the `female_14_50` vs `other` comparison in Tables 6-7!

------------------------------------------------------------------------

## 4. Overview of All Flag Types

Non-interval flags are converted into long format:

- `flag_pre_licence_date`
- `flag_pre_programme_date`
- `flag_future_date`
- `flag_missing_vax_date`
- `flag_unspecified_product`
- `flag_non_programme_product`
- `flag_before_approval`
- `flag_child`
- `flag_not_eligible`
- `flag_same_day_same_product`
- `flag_same_day_mixed_product`

Only records with `flag_value == TRUE` are retained in the long-format table.

Repeat-dose flags from 3.4 (`flag_repeat_dose`, `flag_repeat_same_pregnancy`) are summarised separately with their interval bins. Same for source agreement (3.6).

------------------------------------------------------------------------

## 5. Summary Tables (similar to the covid report)

- All counts are midpoint 6 rounded. Each table is also written unrounded (`*_unrounded.csv`) for checking on the server only.
- Outputs: `output/rsv/rsv_data_quality/{consistency,eligibility,repeat_dose,sources,linkage}/`

### 5.1 Non-interval summaries

- **Table 0** `count_record_flag_count.csv`: flags per record. Contents: `flag_count`, `n_records`, `denom_records_total`.
- **Table 1** `count_overall_noninterval_flags.csv`: each flag across all records. Contents: `n_records`, `n_patients`, total denominators.
- **Table 2** `count_phase_product_noninterval_flags.csv`: phase by product by flag, with records and patients active on the vaccination date as denominators.
- **Table 3** `count_phase_eligibility.csv`: phase by `eligibility_status` by age band by sex.
- **Table 3b** `count_atrisk_components.csv`: records from 2026-09-01 possibly aged 65-74, by at-risk component combination (`crd`, `asthma`, `immuno_disease`, `immuno_treatment`, or `none`) and sex.

### 5.2 Repeat-dose summaries

- **Table 4** `count_repeat_doses.csv`: group (possible maternal, other) by interval bin (1-27, 28-179, 180+ days).
- **Table 5** `count_repeat_product_transition.csv`: previous product by current product by interval bin.

### 5.3 Source agreement summaries

- **Table 6** `table_rsv_sources.csv`: source combinations by phase by age band, plus UpSet counts.
- **Table 7** `table_date_agreement.csv`: date differences between sources, binned as outlined in 3.6.
- **Table 8** `table_vax_by_week_source.csv`: weekly counts by source.
- **Table 8b** `table_sources_by_month.csv`: source combination per person-phase (first record of the phase in any source) by calendar month and group (female 14-50, other), from 2023-07-10. `ravs_period` marks months before, during and after October 2024 (see 5.4).
- **Table 9** `table_snomed_code_mix.csv`: which of the two RSVADMIN_COD codes each source combination uses (as in the flu pipeline).
- **Table 10** `table_decline_contra_conflicts.csv`: patients with a declined or contraindicated code before or on/after their first RSV record.
- **Table 11** `count_first_dose_imd_region.csv`: first RSV record by phase, group, age band, and IMD quintile or region (for rsv-dcea and benchmarking).
- Also: `count_same_day_mixed_product_patterns.csv` (product patterns on mixed days), `count_repeat_flags_phase.csv` (repeat-dose flags by phase), `upset_counts_phase.csv`.

### 5.4 Pregnancy-specific summaries

Pregnancy context: any [PREG_COD](https://www.opencodelists.org/codelist/nhsd-primary-care-domain-refsets/preg_cod/20260630/) code within 280 days before or after the dose (`pregnancy_window_days`). `pregnancy_context` is `before_only`, `after_only`, `before_and_after` or `none`. Codes are extracted for females from 2022-10-01 (280 days before the first licence). A code before the dose supports a maternal dose, a code only after the dose may be a later pregnancy or late recording. This is a crude check before the OpenPregnosis pregnancy episodes/algo is applied (see TBD below).

- **Table 12a** `count_maternal_age_pregnancy_code.csv`: vaccinations-table records in females possibly aged 14-50, by phase, product and `pregnancy_context`. Denominator: all such records in the phase and product.
- **Table 12b** `table_sources_pregnancy_code.csv`: female 14-50 person-phases by source combination and `pregnancy_context` (any code near any record of the person in the phase).
- **RAVS feed (Table 8b):** maternity RSV doses given in hospital and recorded in RAVS were due to flow into GP records from 2024-10-11 (`ravs_feed_due_date`). Before then, maternal doses may appear as "snomed only" (entered by hand at the practice) or be missing from the vaccinations table. Compare the female 14-50 vs other share of "snomed only", "table only" and "table + snomed" by month.

### 5.5 Interim crude mother-infant linkage check

Infants born from 2023-07-01 with a valid `mother_id` in the [`parents`](https://docs.opensafely.org/ehrql/reference/schemas/tpp/#parents) table (separate extract, `1_rsv_infant_dataset_definition.py`) are joined to vaccinated women by `mother_id == patient_id`. Unit: female 14-50 person-phase, dated by its first record in any source (from 2023-07-10). Date of birth is the 1st of the month, so dose-to-birth is in whole months: nearest infant born in the dose month up to 4 months later (`infant_months_after`), else up to 3 months before (`infant_months_before` -> postpartum dose or date error). `full_followup` is FALSE when the dose month + 4 months is after the end date (births not yet observable). Vaccinated women only, no unvaccinated comparison (see 7).

- **Table 13a** `linkage/count_maternal_infant_link.csv`: phase by `full_followup` by `pregnancy_context` by `infant_birth` (`month_0` to `month_4`, `born_3-1_months_before`, `none`). Expect higher linkage with a pregnancy code before the dose.
- **Table 13b** `linkage/count_maternal_infant_link_sources.csv`: phase by `full_followup` by source combination by `linked` (infant born in the dose month to 4 months later). Do "snomed only" doses link as often as doses in the vaccinations table?
- **Caveats:** `parents` may record the person with parental responsibility rather than the birth mother; ambiguous or amended links are removed by ehrQL; the infant must be registered with a TPP practice; no pregnancy outcome, so women whose pregnancy did not end in a live birth (and doses outside pregnancy) count as unlinked.

------------------------------------------------------------------------

## 6. Main Descriptive Results

Summaries for each of the 6 domain (see Chapter 2)

------------------------------------------------------------------------

## 7. Potential Extensions and TBD

- **Double-check exact UK approval date for Abrysvo!**
- **Double-check at-risk cluster definition (3.5)!**
- **Infant antibodies (not extracted - needs ethics approval):** clesrovimab (Enflonsia, target disease `CLESROVIMAB`) is now also in the TPP reference table besides nirsevimab and palivizumab.
- **Pertussis in pregnancy (not extracted - needs ethics approval):** could do same checks, as a comparator?
- **Pregnancy (OpenPregnosis algo):** timing against week 28 and delivery (14+, 10-13 and 0-9 days before, after delivery), repeat doses within one pregnancy, arexvy or mresvia in pregnancy, doses outside any pregnancy, etc.
- **Mother-infant linkage (ideally, needs the OpenPregnosis pregnancy episodes first):**
  - **Linkage by vaccination status:** share of pregnancies with a linked infant in the `parents` table, for vaccinated vs unvaccinated mothers. If linkage differs by vaccination status, it may bias the trial emulation (selection on a post-exposure factor)?
  - **Why pregnancy episodes first:** the denominator must be all live-birth pregnancies, linked or not, and include unvaccinated women (not in the current RSV-record extract, i.e. 5.5, Table 13)
- **Benchmarking:** compare coverage with UKHSA reports by region?

------------------------------------------------------------------------

## 8. ...

------------------------------------------------------------------------