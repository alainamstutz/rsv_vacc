###
# Purpose: Extract infants with a recorded mother (parents table), for the interim crude mother-infant linkage check (rsv_report.md, section 4.5).
# Population: born from 2023-07-01 (month of the first RSV vaccine licence) and a valid mother_id.
# The R script joins mother_id to the patient_id of vaccinated women aged 14-50.
# Note: date of birth is the 1st of the month (OpenSAFELY default), so dose-to-birth intervals are in whole months.
###

from ehrql import create_dataset
from ehrql.tables.tpp import parents, patients

dataset = create_dataset()
dataset.configure_dummy_data(population_size=1000)

dataset.define_population(
    patients.date_of_birth.is_on_or_after("2023-07-01")
    & parents.mother_id.is_not_null()
)

dataset.birth_date = patients.date_of_birth
dataset.mother_id = parents.mother_id
