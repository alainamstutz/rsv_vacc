# Codelist objects from codelist files imported by codelists.txt spec

import csv
from ehrql import codelist_from_csv

#######################################################
# RSV vaccination
#######################################################

# SNOMED CT: RSV vaccination given, declined, contraindicated
rsv_vac_snomed = codelist_from_csv(
    "codelists/nhsd-primary-care-domain-refsets-rsvadmin_cod.csv",
    column="code",
)
rsv_declined_snomed = codelist_from_csv(
    "codelists/nhsd-primary-care-domain-refsets-rsvdec_cod.csv",
    column="code",
)
rsv_contraindicated_snomed = codelist_from_csv(
    "codelists/nhsd-primary-care-domain-refsets-rsvcon_cod.csv",
    column="code",
)

# dm+d: there is no NHS drug refset for RSV vaccines.
# We take the RSV vaccines from the OpenSAFELY BNF chapter 14 dm+d codelist. Version 32a6ff78 has 4 rows:
# 2 VMPs (RSV vaccine recombinant adjuvanted = Arexvy; bivalent recombinant = Abrysvo) and the 2 AMPs (Arexvy, Abrysvo) 
# mRESVIA is not in this list yet (contraindicated for pregnant)
RSV_BNF_PREFIX = "1404000AW"
with open(
    "codelists/opensafely-bnf-chapter-14-immunological-products-and-vaccines-dmd.csv"
) as f:
    rsv_vac_drug = sorted(
        row["code"] for row in csv.DictReader(f)
        if row["bnf_code"].startswith(RSV_BNF_PREFIX)
    )

# Pregnancy context: codes indicating the patient is pregnant
pregnancy_snomed = codelist_from_csv(
    "codelists/nhsd-primary-care-domain-refsets-preg_cod.csv",
    column="code",
)

# Eligibility context: care home
carehome_snomed = codelist_from_csv(
    "codelists/nhsd-primary-care-domain-refsets-carehome_cod.csv",
    column="code",
)

# Eligibility context: at-risk 65-74 (from 2026-09-01)
# Own definition from the Green Book (chronic respiratory disease including poorly controlled asthma & immunosuppression due to disease or treatment).

## chronic respiratory disease
crd_snomed = codelist_from_csv(
    "codelists/nhsd-primary-care-domain-refsets-crdatrisk1_cod.csv",
    column="code",
)

## poorly controlled asthma
asthma_snomed = codelist_from_csv(
    "codelists/nhsd-primary-care-domain-refsets-ast_cod.csv",
    column="code",
)
asthma_resolved_snomed = codelist_from_csv(
    "codelists/nhsd-primary-care-domain-refsets-astres_cod.csv",
    column="code",
)
asthma_admission_snomed = codelist_from_csv(
    "codelists/nhsd-primary-care-domain-refsets-astadmsn_cod.csv",
    column="code",
)
asthma_ics_drug = codelist_from_csv(
    "codelists/nhs-drug-refsets-asttrtatrisk1_cod.csv",
    column="code",
)

## immunosuppression due to disease
immunosuppression_snomed = codelist_from_csv(
    "codelists/nhsd-primary-care-domain-refsets-imatrisk1_cod.csv",
    column="code",
)
immunosuppression_resolved_snomed = codelist_from_csv(
    "codelists/nhsd-primary-care-domain-refsets-imresatrisk1_cod.csv",
    column="code",
)

## immunosuppression due to treatment, or time-limited
immunosuppression_procedure_snomed = codelist_from_csv(
    "codelists/nhsd-primary-care-domain-refsets-imtrtatrisk1_cod.csv",
    column="code",
)
immunosuppression_temporary_snomed = codelist_from_csv(
    "codelists/nhsd-primary-care-domain-refsets-imtemp_cod.csv",
    column="code",
)
# systemic immunosuppressant drugs. The two refsets also contain drugs that are not immunosuppressive at usual doses (hydroxychloroquine, sulfasalazine, mesalazine/5-ASA, penicillamine). 
# These are dropped
NOT_IMMUNOSUPPRESSIVE = {
    # hydroxychloroquine
    "hydroxychloroquine", "plaquenil", "quinoric",
    # sulfasalazine
    "sulfasalazine", "salazopyrin", "sulazine",
    # mesalazine
    "mesalazine", "asacol", "octasa", "pentasa", "salofalk", "mezavant",
    "zintasa", "ipocol", "mesren", "salcrozine", "zyduco",
    # penicillamine
    "penicillamine", "distamine", "metalcaptase",
}
immunosuppression_drug = []
for path in (
    "codelists/nhs-drug-refsets-eppmiscimmdrug_cod.csv",
    "codelists/nhs-drug-refsets-immorgtranspdrug_cod.csv",
):
    with open(path) as f:
        immunosuppression_drug += [
            row["code"] for row in csv.DictReader(f)
            if row["term"].split()[0].strip('"').lower() not in NOT_IMMUNOSUPPRESSIVE
        ]
immunosuppression_drug = sorted(set(immunosuppression_drug))
