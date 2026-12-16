# rsv_vacc

[View on OpenSAFELY](https://jobs.opensafely.org/repo/https%253A%252F%252Fgithub.com%252Fopensafely%252Frsv_vacc)

Details of the purpose and any published outputs from this project can be found at the link above.

The contents of this repository MUST NOT be considered an accurate or valid representation of the study or its purpose. 
This repository may reflect an incomplete or incorrect analysis with no further ongoing work.
The content has ONLY been made public to support the OpenSAFELY [open science and transparency principles](https://www.opensafely.org/about/#contributing-to-best-practice-around-open-science) and to support the sharing of re-usable code for other subsequent users.
No clinical, policy or safety conclusions must be drawn from the contents of this repository.

# Repository description

Descriptive data quality checks of RSV vaccination records in OpenSAFELY-TPP. It adapts [opensafely/vaccines-data-quality](https://github.com/opensafely/vaccines-data-quality) (COVID-19 and flu) to the NHS RSV programme.

It checks:
- dates and products
- doses on the same day, and repeat doses
- eligibility on the vaccination date
- agreement between three sources: the vaccinations table, SNOMED CT codes and dm+d prescriptions

For maternal doses it also checks:
- pregnancy codes around the dose
- whether maternity doses recorded in RAVS are in GP records

These checks inform the feasibility of further RSV vaccines studies.

The full specification, with definitions of all flags and output tables, is in [`analysis/rsv/rsv_report.md`](analysis/rsv/rsv_report.md).

# Structure

| Path | Content |
|---|---|
| [`analysis/rsv/rsv_report.md`](analysis/rsv/rsv_report.md) | Specification: data sources, programme phases, flag definitions, summary tables |
| [`analysis/rsv/0_rsv_design.R`](analysis/rsv/0_rsv_design.R) | Design parameters: study dates, programme phases, products, age bands, windows |
| [`analysis/rsv/1_rsv_dataset_definition.py`](analysis/rsv/1_rsv_dataset_definition.py) | ehrQL: event-level RSV records from all three sources, plus patient-level info (requires `event_level_data`) |
| [`analysis/rsv/fn_rsv_data_quality.R`](analysis/rsv/fn_rsv_data_quality.R) | Helper functions and dummy data for local runs |
| [`analysis/rsv/2_rsv_data_quality.R`](analysis/rsv/2_rsv_data_quality.R) | Flags and summary tables |
| [`analysis/codelists.py`](analysis/codelists.py), [`codelists/`](codelists/) | Codelists (NHSD primary care and drug refsets, OpenSAFELY dm+d) |
| [`project.yaml`](project.yaml) | Actions: `extract_rsv`, `extract_infants`, `report_data_quality_rsv` |

Outputs are in `output/rsv/rsv_data_quality/{consistency,eligibility,repeat_dose,sources,linkage}/`. All counts are rounded to the nearest 6 (midpoint).

# About the OpenSAFELY framework

The OpenSAFELY framework is a Trusted Research Environment (TRE) for electronic
health records research in the NHS, with a focus on public accountability and
research quality.

Read more at [OpenSAFELY.org](https://opensafely.org).

# Licences
As standard, research projects have a MIT license. 
