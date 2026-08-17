script_arg <- grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE)
script_path <- normalizePath(sub("^--file=", "", script_arg[1]), winslash = "/")
root_dir <- normalizePath(file.path(dirname(script_path), ".."), winslash = "/")
out_dir <- file.path(
  root_dir, "outputs", "corrected_sodium_supplementary_sensitivity_20260806"
)
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

bootstrap_n <- 2000L
formula_map <- c(
  "No correction" = "predicted_followup_na_null",
  "Katz 1.6" = "predicted_followup_na_katz",
  "Hillier 2.4" = "predicted_followup_na_hillier"
)

load_events <- function(path, database) {
  data <- read.csv(path, check.names = FALSE)
  stopifnot(nrow(data) > 0L)
  as_flag <- function(x) {
    if (is.logical(x)) return(x)
    value <- tolower(as.character(x))
    stopifnot(all(value %in% c("t", "f", "true", "false")))
    value %in% c("t", "true")
  }
  data$lab_dka <- as_flag(data$lab_dka)
  data$lab_hhs <- as_flag(data$lab_hhs)
  data$predicted_followup_na_null <- data$baseline_na
  if (database == "MIMIC-IV") {
    data$lab_dka_assessable <-
      !is.na(data$baseline_bicarbonate) & !is.na(data$baseline_ph)
  } else {
    data$lab_dka_assessable <- as_flag(data$lab_dka_assessable)
  }
  stopifnot(
    all(!is.na(data$lab_dka_assessable)),
    all(!is.na(data$lab_dka)),
    all(!is.na(data$lab_hhs)),
    all(!is.na(data$followup_na)),
    all(vapply(formula_map, function(x) !anyNA(data[[x]]), logical(1)))
  )
  data
}

lab_crisis_sets <- function(data) {
  list(
    definite_lab_dka_hhs_excluded = data[
      !(data$lab_dka_assessable & data$lab_dka) & !data$lab_hhs,
      ,
      drop = FALSE
    ],
    complete_case_lab_dka_hhs_excluded = data[
      data$lab_dka_assessable & !data$lab_dka & !data$lab_hhs,
      ,
      drop = FALSE
    ]
  )
}

cluster_boot_index <- function(cluster_rows) {
  sampled <- sample.int(
    length(cluster_rows), length(cluster_rows), replace = TRUE
  )
  unlist(cluster_rows[sampled], use.names = FALSE)
}

paired_delta_mae <- function(data, reference, comparator, database) {
  reference_error <- abs(
    data[[formula_map[[reference]]]] - data$followup_na
  )
  comparator_error <- abs(
    data[[formula_map[[comparator]]]] - data$followup_na
  )
  difference <- comparator_error - reference_error
  if (database == "MIMIC-IV") {
    boot <- replicate(bootstrap_n, {
      idx <- sample.int(nrow(data), nrow(data), replace = TRUE)
      mean(difference[idx])
    })
    bootstrap_unit <- "patient"
    n_bootstrap_units <- nrow(data)
  } else {
    cluster_rows <- split(seq_len(nrow(data)), data$hospitalid)
    boot <- replicate(bootstrap_n, {
      idx <- cluster_boot_index(cluster_rows)
      mean(difference[idx])
    })
    bootstrap_unit <- "hospital"
    n_bootstrap_units <- length(cluster_rows)
  }
  data.frame(
    contrast = paste(comparator, "MAE minus", reference, "MAE"),
    reference = reference,
    comparator = comparator,
    n = nrow(data),
    bootstrap_unit = bootstrap_unit,
    n_bootstrap_units = n_bootstrap_units,
    bootstrap_replicates = bootstrap_n,
    mean_difference = mean(difference),
    ci_lower_95 = unname(quantile(boot, 0.025)),
    ci_upper_95 = unname(quantile(boot, 0.975)),
    row.names = NULL
  )
}

analyse_database <- function(data, database) {
  sets <- lab_crisis_sets(data)
  contrasts <- list(
    c("No correction", "Katz 1.6"),
    c("No correction", "Hillier 2.4"),
    c("Katz 1.6", "Hillier 2.4")
  )
  set.seed(2025)
  do.call(rbind, lapply(names(sets), function(definition) {
    do.call(rbind, lapply(contrasts, function(pair) {
      data.frame(
        database = database,
        sensitivity_definition = definition,
        paired_delta_mae(
          sets[[definition]], pair[1], pair[2], database
        ),
        row.names = NULL
      )
    }))
  }))
}

mimic <- load_events(
  file.path(
    root_dir, "outputs", "mimic_corrected_sodium_calibration_final_20260730",
    "mimic_event_level.csv"
  ),
  "MIMIC-IV"
)
eicu <- load_events(
  file.path(
    root_dir, "outputs", "eicu_corrected_sodium_calibration_20260730",
    "eicu_event_level.csv"
  ),
  "eICU-CRD"
)
stopifnot(nrow(mimic) == 1539L, nrow(eicu) == 643L)

paired <- rbind(
  analyse_database(mimic, "MIMIC-IV"),
  analyse_database(eicu, "eICU-CRD")
)
stopifnot(nrow(paired) == 12L, all(paired$bootstrap_replicates == 2000L))
write.csv(
  paired,
  file.path(out_dir, "table_lab_crisis_paired_delta_mae.csv"),
  row.names = FALSE
)

availability_row <- function(data, database) {
  data.frame(
    database = database,
    n = nrow(data),
    ph_available_n = sum(!is.na(data$baseline_ph)),
    ph_available_pct = mean(!is.na(data$baseline_ph)),
    bicarbonate_available_n = sum(!is.na(data$baseline_bicarbonate)),
    bicarbonate_available_pct = mean(!is.na(data$baseline_bicarbonate)),
    dka_assessable_n = sum(data$lab_dka_assessable),
    dka_assessable_pct = mean(data$lab_dka_assessable),
    definite_exclusion_n = nrow(
      lab_crisis_sets(data)$definite_lab_dka_hhs_excluded
    ),
    complete_case_exclusion_n = nrow(
      lab_crisis_sets(data)$complete_case_lab_dka_hhs_excluded
    ),
    row.names = NULL
  )
}
availability <- rbind(
  availability_row(mimic, "MIMIC-IV"),
  availability_row(eicu, "eICU-CRD")
)
write.csv(
  availability,
  file.path(out_dir, "table_lab_crisis_availability.csv"),
  row.names = FALSE
)

validation <- data.frame(
  check = c(
    "paired_rows", "mimic_final_n", "eicu_final_n",
    "mimic_ph_available_n", "eicu_ph_available_n",
    "mimic_complete_case_n", "eicu_complete_case_n",
    "bootstrap_replicates", "random_seed"
  ),
  value = c(
    nrow(paired), nrow(mimic), nrow(eicu),
    availability$ph_available_n[availability$database == "MIMIC-IV"],
    availability$ph_available_n[availability$database == "eICU-CRD"],
    availability$complete_case_exclusion_n[availability$database == "MIMIC-IV"],
    availability$complete_case_exclusion_n[availability$database == "eICU-CRD"],
    bootstrap_n, 2025L
  )
)
write.csv(
  validation,
  file.path(out_dir, "validation.csv"),
  row.names = FALSE
)

print(paired)
print(availability)
