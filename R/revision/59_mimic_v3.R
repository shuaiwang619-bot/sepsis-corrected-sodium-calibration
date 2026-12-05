# MIMIC revision of the R 59 checks. Row order and original patient unit are preserved.
check_mimic <- function(d) {
  check(nrow(d) == 1539L && !anyDuplicated(d$cluster), "MIMIC patient units")
  check(all(!is.na(d$isotonic_ml) & d$isotonic_ml >= 0), "MIMIC isotonic volumes")
  check(!anyNA(d$given) && !anyNA(d$strong_sodium_or_osmotic_therapy), "MIMIC exposure flags")
  validate_v3(d)
}
