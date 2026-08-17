# Security and Privacy

## Included

- SQL cohort definitions
- R and Python analysis code
- Documentation and aggregate expected-result checkpoints

## Excluded

- Raw MIMIC-IV or eICU-CRD data
- Patient-, admission-, stay-, specimen-, or hospital-level exports
- Screening-level and event-level analysis files
- Credentials, passwords, access tokens, connection strings, and environment files
- Manuscripts, author forms, reviewer correspondence, and submission files
- Local hospital or NWICU material

## Safe use

All generated data and outputs must remain in ignored local directories. Before any future release, inspect staged files and run a fixed-string scan for credentials, absolute user paths, patient identifiers, and prohibited data filenames. Do not weaken `.gitignore` rules to commit generated patient-level files.

The presence of identifier column names in SQL or analysis code is necessary to define clustering and deduplication. No identifier values are included in this repository.
