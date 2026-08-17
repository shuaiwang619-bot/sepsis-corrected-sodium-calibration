options(stringsAsFactors = FALSE)

seed <- 2025L
bootstrap_n <- 2000L
out_dir <- file.path(
  "outputs", "corrected_sodium_figure_drafts_20260805"
)
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

cohort_files <- c(
  "MIMIC-IV" = file.path(
    "outputs", "mimic_corrected_sodium_calibration_final_20260730",
    "mimic_event_level.csv"
  ),
  "eICU-CRD" = file.path(
    "outputs", "eicu_corrected_sodium_calibration_20260730",
    "eicu_event_level.csv"
  )
)
strata_files <- c(
  "MIMIC-IV" = file.path(
    "outputs", "mimic_corrected_sodium_calibration_final_20260730",
    "table_absolute_delta_glucose_strata.csv"
  ),
  "eICU-CRD" = file.path(
    "outputs", "eicu_corrected_sodium_calibration_20260730",
    "table_absolute_delta_glucose_strata.csv"
  )
)
expected_n <- c("MIMIC-IV" = 1539L, "eICU-CRD" = 643L)
formula_columns <- c(
  "Katz 1.6" = "predicted_followup_na_katz",
  "Hillier 2.4" = "predicted_followup_na_hillier"
)
stratum_levels <- c("<25", "25-99", ">=100")

assign_stratum <- function(delta_glucose) {
  cut(
    abs(delta_glucose),
    breaks = c(-Inf, 25, 100, Inf),
    right = FALSE,
    labels = stratum_levels
  )
}

bootstrap_mean <- function(difference, data, database) {
  if (database == "MIMIC-IV") {
    return(replicate(
      bootstrap_n,
      mean(difference[sample.int(length(difference), length(difference), replace = TRUE)])
    ))
  }
  cluster_rows <- split(seq_along(difference), data$hospitalid)
  replicate(bootstrap_n, {
    sampled <- sample.int(length(cluster_rows), length(cluster_rows), replace = TRUE)
    index <- unlist(cluster_rows[sampled], use.names = FALSE)
    mean(difference[index])
  })
}

analyse_database <- function(database) {
  data <- read.csv(cohort_files[[database]], check.names = FALSE)
  required <- c(
    "followup_na", "baseline_na", "delta_glucose", unname(formula_columns)
  )
  if (database == "eICU-CRD") required <- c(required, "hospitalid")
  stopifnot(
    nrow(data) == expected_n[[database]],
    !anyNA(data[required])
  )
  data$stratum <- assign_stratum(data$delta_glucose)

  rows <- list()
  row_i <- 1L
  for (stratum in stratum_levels) {
    subset <- data[data$stratum == stratum, , drop = FALSE]
    no_correction_error <- abs(subset$baseline_na - subset$followup_na)
    set.seed(seed)
    for (formula in names(formula_columns)) {
      formula_error <- abs(
        subset[[formula_columns[[formula]]]] - subset$followup_na
      )
      difference <- formula_error - no_correction_error
      boot <- bootstrap_mean(difference, subset, database)
      interval <- quantile(boot, c(0.025, 0.975), names = FALSE)
      rows[[row_i]] <- data.frame(
        database = database,
        stratum = stratum,
        formula = formula,
        n = nrow(subset),
        bootstrap_unit = ifelse(
          database == "MIMIC-IV", "patient", "hospital"
        ),
        n_bootstrap_units = if (database == "MIMIC-IV") {
          nrow(subset)
        } else {
          length(unique(subset$hospitalid))
        },
        bootstrap_replicates = bootstrap_n,
        no_correction_mae = mean(no_correction_error),
        delta_mae = mean(difference),
        ci_lower_95 = interval[1],
        ci_upper_95 = interval[2]
      )
      row_i <- row_i + 1L
    }
  }

  result <- do.call(rbind, rows)
  published <- read.csv(strata_files[[database]], check.names = FALSE)
  published <- published[published$subset_type == "absolute_delta_glucose", ]
  for (i in seq_len(nrow(result))) {
    no_mae <- published$mae[
      published$subset_level == result$stratum[i] &
        published$formula == "No correction"
    ]
    formula_mae <- published$mae[
      published$subset_level == result$stratum[i] &
        published$formula == result$formula[i]
    ]
    stopifnot(
      length(no_mae) == 1L,
      length(formula_mae) == 1L,
      abs(result$no_correction_mae[i] - no_mae) < 1e-12,
      abs(result$delta_mae[i] - (formula_mae - no_mae)) < 1e-12
    )
  }
  result
}

results <- do.call(rbind, lapply(names(cohort_files), analyse_database))
stopifnot(
  nrow(results) == 12L,
  all(results$ci_lower_95 <= results$delta_mae),
  all(results$delta_mae <= results$ci_upper_95)
)

write.csv(
  results,
  file.path(out_dir, "Figure_3_glucose_change_strata_data.csv"),
  row.names = FALSE
)
print(results)
