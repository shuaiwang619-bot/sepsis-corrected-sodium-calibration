# eICU revision of the R 60 checks. Resample hospitals and retain every stay in each sampled hospital.
check_eicu <- function(d) {
  check(nrow(d) == 643L && length(unique(d$cluster)) == 129L && !anyNA(d$cluster), "eICU hospital units")
  check(!anyNA(d$drip), "eICU positive-rate infusion documentation")
  validate_v3(d)
}
