options(stringsAsFactors = FALSE)

seed <- 2025L
bootstrap_n <- 2000L
set.seed(seed)

out_dir <- file.path(
  "outputs", "corrected_sodium_coefficient_transportability_20260805"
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
expected_n <- c("MIMIC-IV" = 1539L, "eICU-CRD" = 643L)
expected_high_change_n <- c("MIMIC-IV" = 318L, "eICU-CRD" = 185L)
bootstrap_unit <- c("MIMIC-IV" = "patient", "eICU-CRD" = "hospital")

prepare_data <- function(database) {
  data <- read.csv(
    cohort_files[[database]],
    na.strings = c("", "NA"),
    check.names = FALSE
  )
  cluster_col <- if (database == "MIMIC-IV") "subject_id" else "hospitalid"
  required <- c(
    cluster_col, "baseline_na", "followup_na", "baseline_glucose",
    "followup_glucose", "predicted_followup_na_katz",
    "predicted_followup_na_hillier"
  )
  stopifnot(
    all(required %in% names(data)),
    nrow(data) == expected_n[[database]],
    !anyNA(data[, required])
  )
  data$.cluster <- as.character(data[[cluster_col]])
  data$.a <- data$baseline_na - data$followup_na
  data$.x <- (data$baseline_glucose - data$followup_glucose) / 100
  stopifnot(
    max(abs(
      data$baseline_na + 1.6 * data$.x -
        data$predicted_followup_na_katz
    )) < 1e-8,
    max(abs(
      data$baseline_na + 2.4 * data$.x -
        data$predicted_followup_na_hillier
    )) < 1e-8,
    sum(abs(data$.x) >= 1) == expected_high_change_n[[database]]
  )
  data
}

weighted_median <- function(value, weight) {
  order_index <- order(value)
  value <- value[order_index]
  weight <- weight[order_index]
  cumulative <- cumsum(weight)
  half <- sum(weight) / 2
  index <- which(cumulative >= half)[1]
  if (
    index < length(value) &&
      abs(cumulative[index] - half) <= .Machine$double.eps * sum(weight) * 10
  ) {
    return(mean(value[c(index, index + 1)]))
  }
  value[index]
}

estimate_k <- function(data, target) {
  if (target == "MAE") {
    keep <- abs(data$.x) > .Machine$double.eps
    return(weighted_median(-data$.a[keep] / data$.x[keep], abs(data$.x[keep])))
  }
  stopifnot(target == "MSE", sum(data$.x^2) > 0)
  -sum(data$.a * data$.x) / sum(data$.x^2)
}

error_at_k <- function(data, k) data$.a + k * data$.x

loss_at_k <- function(data, k, target) {
  error <- error_at_k(data, k)
  if (target == "MAE") mean(abs(error)) else mean(error^2)
}

performance <- function(data, k) {
  absolute_error <- abs(error_at_k(data, k))
  c(
    mae = mean(absolute_error),
    rmse = sqrt(mean(absolute_error^2)),
    over_5_pct = 100 * mean(absolute_error > 5),
    over_8_pct = 100 * mean(absolute_error > 8)
  )
}

cluster_rows <- function(data) split(seq_len(nrow(data)), data$.cluster)

resample_cluster_rows <- function(rows) {
  selected <- sample.int(length(rows), length(rows), replace = TRUE)
  unlist(rows[selected], use.names = FALSE)
}

validation_sets <- function(data) {
  list(
    overall = data,
    abs_delta_glucose_ge_100 = data[abs(data$.x) >= 1, , drop = FALSE]
  )
}

q95 <- function(x) {
  quantile(x, c(0.025, 0.975), names = FALSE, na.rm = TRUE)
}

transport_analysis <- function(derivation_name, validation_name) {
  derivation <- cohorts[[derivation_name]]
  validation <- validation_sets(cohorts[[validation_name]])
  derivation_clusters <- cluster_rows(derivation)
  validation_clusters <- lapply(validation, cluster_rows)
  k_mae <- estimate_k(derivation, "MAE")
  k_mse <- estimate_k(derivation, "MSE")

  point_rows <- lapply(names(validation), function(set_name) {
    current <- validation[[set_name]]
    adaptive <- performance(current, k_mae)
    katz <- performance(current, 1.6)
    hillier <- performance(current, 2.4)
    data.frame(
      derivation_database = derivation_name,
      validation_database = validation_name,
      analysis_set = set_name,
      validation_n = nrow(current),
      validation_bootstrap_units = length(validation_clusters[[set_name]]),
      validation_bootstrap_unit = bootstrap_unit[[validation_name]],
      derived_k_mae = k_mae,
      adaptive_mae = adaptive["mae"],
      katz_mae = katz["mae"],
      hillier_mae = hillier["mae"],
      delta_mae_adaptive_minus_katz = adaptive["mae"] - katz["mae"],
      adaptive_over_5_pct = adaptive["over_5_pct"],
      katz_over_5_pct = katz["over_5_pct"],
      delta_over_5_pp_adaptive_minus_katz =
        adaptive["over_5_pct"] - katz["over_5_pct"],
      adaptive_over_8_pct = adaptive["over_8_pct"],
      katz_over_8_pct = katz["over_8_pct"],
      delta_over_8_pp_adaptive_minus_katz =
        adaptive["over_8_pct"] - katz["over_8_pct"],
      row.names = NULL
    )
  })
  point <- do.call(rbind, point_rows)

  mse_point_rows <- lapply(names(validation), function(set_name) {
    current <- validation[[set_name]]
    adaptive <- performance(current, k_mse)
    katz <- performance(current, 1.6)
    hillier <- performance(current, 2.4)
    data.frame(
      derivation_database = derivation_name,
      validation_database = validation_name,
      analysis_set = set_name,
      validation_n = nrow(current),
      validation_bootstrap_units = length(validation_clusters[[set_name]]),
      validation_bootstrap_unit = bootstrap_unit[[validation_name]],
      derived_k_mse = k_mse,
      adaptive_rmse = adaptive["rmse"],
      katz_rmse = katz["rmse"],
      hillier_rmse = hillier["rmse"],
      delta_rmse_adaptive_minus_katz = adaptive["rmse"] - katz["rmse"],
      row.names = NULL
    )
  })
  mse_point <- do.call(rbind, mse_point_rows)

  boot_columns <- c(
    "k_mae", "k_mse",
    unlist(lapply(names(validation), function(set_name) {
      paste0(
        set_name,
        c(
          "_delta_mae", "_delta_over_5_pp", "_delta_over_8_pp",
          "_delta_rmse_mse_k"
        )
      )
    }))
  )
  boot <- matrix(
    NA_real_, nrow = bootstrap_n, ncol = length(boot_columns),
    dimnames = list(NULL, boot_columns)
  )
  for (b in seq_len(bootstrap_n)) {
    derivation_boot <- derivation[
      resample_cluster_rows(derivation_clusters), , drop = FALSE
    ]
    current_k_mae <- estimate_k(derivation_boot, "MAE")
    current_k_mse <- estimate_k(derivation_boot, "MSE")
    boot[b, "k_mae"] <- current_k_mae
    boot[b, "k_mse"] <- current_k_mse
    for (set_name in names(validation)) {
      current <- validation[[set_name]][
        resample_cluster_rows(validation_clusters[[set_name]]), , drop = FALSE
      ]
      adaptive <- performance(current, current_k_mae)
      adaptive_mse_k <- performance(current, current_k_mse)
      katz <- performance(current, 1.6)
      boot[b, paste0(set_name, "_delta_mae")] <-
        adaptive["mae"] - katz["mae"]
      boot[b, paste0(set_name, "_delta_over_5_pp")] <-
        adaptive["over_5_pct"] - katz["over_5_pct"]
      boot[b, paste0(set_name, "_delta_over_8_pp")] <-
        adaptive["over_8_pct"] - katz["over_8_pct"]
      boot[b, paste0(set_name, "_delta_rmse_mse_k")] <-
        adaptive_mse_k["rmse"] - katz["rmse"]
    }
  }

  for (set_name in names(validation)) {
    row_index <- which(point$analysis_set == set_name)
    mae_ci <- q95(boot[, paste0(set_name, "_delta_mae")])
    over_5_ci <- q95(boot[, paste0(set_name, "_delta_over_5_pp")])
    over_8_ci <- q95(boot[, paste0(set_name, "_delta_over_8_pp")])
    point$delta_mae_ci_lower_95[row_index] <- mae_ci[1]
    point$delta_mae_ci_upper_95[row_index] <- mae_ci[2]
    point$delta_over_5_pp_ci_lower_95[row_index] <- over_5_ci[1]
    point$delta_over_5_pp_ci_upper_95[row_index] <- over_5_ci[2]
    point$delta_over_8_pp_ci_lower_95[row_index] <- over_8_ci[1]
    point$delta_over_8_pp_ci_upper_95[row_index] <- over_8_ci[2]
    rmse_ci <- q95(boot[, paste0(set_name, "_delta_rmse_mse_k")])
    mse_point$delta_rmse_ci_lower_95[
      mse_point$analysis_set == set_name
    ] <- rmse_ci[1]
    mse_point$delta_rmse_ci_upper_95[
      mse_point$analysis_set == set_name
    ] <- rmse_ci[2]
  }
  list(
    point = point,
    mse_point = mse_point,
    k = c(MAE = k_mae, MSE = k_mse),
    k_boot = boot[, c("k_mae", "k_mse"), drop = FALSE]
  )
}

cohorts <- lapply(names(cohort_files), prepare_data)
names(cohorts) <- names(cohort_files)

set.seed(seed)
mimic_to_eicu <- transport_analysis("MIMIC-IV", "eICU-CRD")
set.seed(seed)
eicu_to_mimic <- transport_analysis("eICU-CRD", "MIMIC-IV")
transport_results <- list(
  "MIMIC-IV" = mimic_to_eicu,
  "eICU-CRD" = eicu_to_mimic
)

coefficient_rows <- list()
row_index <- 1L
for (database in names(transport_results)) {
  result <- transport_results[[database]]
  data <- cohorts[[database]]
  for (target in c("MAE", "MSE")) {
    k_name <- tolower(target)
    k <- result$k[[target]]
    ci <- q95(result$k_boot[, paste0("k_", k_name)])
    coefficient_rows[[row_index]] <- data.frame(
      database = database,
      optimization_target = target,
      n = nrow(data),
      n_bootstrap_units = length(unique(data$.cluster)),
      bootstrap_unit = bootstrap_unit[[database]],
      bootstrap_replicates = bootstrap_n,
      objective_unit = if (target == "MAE") "mmol/L" else "(mmol/L)^2",
      k = k,
      k_ci_lower_95 = ci[1],
      k_ci_upper_95 = ci[2],
      training_objective_at_k = loss_at_k(data, k, target),
      training_objective_at_katz_1_6 = loss_at_k(data, 1.6, target),
      in_sample_improvement_vs_katz =
        loss_at_k(data, 1.6, target) - loss_at_k(data, k, target),
      row.names = NULL
    )
    row_index <- row_index + 1L
  }
}
coefficients <- do.call(rbind, coefficient_rows)
transport <- rbind(mimic_to_eicu$point, eicu_to_mimic$point)
transport_mse <- rbind(
  mimic_to_eicu$mse_point,
  eicu_to_mimic$mse_point
)

stopifnot(
  nrow(coefficients) == 4L,
  nrow(transport) == 4L,
  nrow(transport_mse) == 4L,
  all(coefficients$in_sample_improvement_vs_katz >= -1e-12),
  all(transport$delta_mae_adaptive_minus_katz > 0),
  all(transport_mse$delta_rmse_adaptive_minus_katz > 0),
  transport$validation_n[
    transport$validation_database == "eICU-CRD" &
      transport$analysis_set == "abs_delta_glucose_ge_100"
  ] == 185L,
  transport$validation_n[
    transport$validation_database == "MIMIC-IV" &
      transport$analysis_set == "abs_delta_glucose_ge_100"
  ] == 318L
)

write.csv(
  coefficients,
  file.path(out_dir, "table_empirical_coefficients.csv"),
  row.names = FALSE
)
write.csv(
  transport,
  file.path(out_dir, "table_cross_database_transportability.csv"),
  row.names = FALSE
)
write.csv(
  transport_mse,
  file.path(out_dir, "table_cross_database_mse_sensitivity.csv"),
  row.names = FALSE
)

manifest <- data.frame(
  item = c(
    "analysis_status", "positioning", "seed", "bootstrap_replicates",
    "primary_derivation", "primary_validation", "primary_target",
    "mimic_input_md5", "eicu_input_md5"
  ),
  value = c(
    "complete", "post hoc exploratory sensitivity analysis", seed,
    bootstrap_n, "MIMIC-IV", "eICU-CRD", "MAE",
    unname(tools::md5sum(cohort_files[["MIMIC-IV"]])),
    unname(tools::md5sum(cohort_files[["eICU-CRD"]]))
  )
)
write.csv(manifest, file.path(out_dir, "analysis_manifest.csv"), row.names = FALSE)

mimic_mae <- coefficients[
  coefficients$database == "MIMIC-IV" &
    coefficients$optimization_target == "MAE", ]
eicu_mae <- coefficients[
  coefficients$database == "eICU-CRD" &
    coefficients$optimization_target == "MAE", ]
primary_overall <- transport[
  transport$derivation_database == "MIMIC-IV" &
    transport$analysis_set == "overall", ]
primary_high <- transport[
  transport$derivation_database == "MIMIC-IV" &
    transport$analysis_set == "abs_delta_glucose_ge_100", ]
reverse_overall <- transport[
  transport$derivation_database == "eICU-CRD" &
    transport$analysis_set == "overall", ]
reverse_high <- transport[
  transport$derivation_database == "eICU-CRD" &
    transport$analysis_set == "abs_delta_glucose_ge_100", ]
primary_mse_overall <- transport_mse[
  transport_mse$derivation_database == "MIMIC-IV" &
    transport_mse$analysis_set == "overall", ]
primary_mse_high <- transport_mse[
  transport_mse$derivation_database == "MIMIC-IV" &
    transport_mse$analysis_set == "abs_delta_glucose_ge_100", ]

summary_lines <- c(
  "# Post hoc empirical-coefficient transportability audit",
  "",
  "This is an exploratory sensitivity analysis, not a new-equation derivation claim.",
  "MAE was the primary optimization target; MSE was secondary.",
  "",
  sprintf(
    "- MIMIC-IV MAE-optimal k: %.3f (bootstrap 95%% CI %.3f to %.3f); in-sample MAE gain versus Katz: %.4f mmol/L.",
    mimic_mae$k, mimic_mae$k_ci_lower_95, mimic_mae$k_ci_upper_95,
    mimic_mae$in_sample_improvement_vs_katz
  ),
  sprintf(
    "- eICU-CRD MAE-optimal k: %.3f (hospital-cluster bootstrap 95%% CI %.3f to %.3f); in-sample MAE gain versus Katz: %.4f mmol/L.",
    eicu_mae$k, eicu_mae$k_ci_lower_95, eicu_mae$k_ci_upper_95,
    eicu_mae$in_sample_improvement_vs_katz
  ),
  sprintf(
    "- MIMIC-derived k applied to eICU overall: delta MAE versus Katz %+0.4f mmol/L (95%% CI %+0.4f to %+0.4f).",
    primary_overall$delta_mae_adaptive_minus_katz,
    primary_overall$delta_mae_ci_lower_95,
    primary_overall$delta_mae_ci_upper_95
  ),
  sprintf(
    "- MIMIC-derived k applied to eICU |delta glucose| >=100 mg/dL: delta MAE versus Katz %+0.4f mmol/L (95%% CI %+0.4f to %+0.4f).",
    primary_high$delta_mae_adaptive_minus_katz,
    primary_high$delta_mae_ci_lower_95,
    primary_high$delta_mae_ci_upper_95
  ),
  sprintf(
    "- Reverse eICU-to-MIMIC analysis: delta MAE versus Katz %+0.4f mmol/L overall and %+0.4f mmol/L for |delta glucose| >=100 mg/dL.",
    reverse_overall$delta_mae_adaptive_minus_katz,
    reverse_high$delta_mae_adaptive_minus_katz
  ),
  sprintf(
    "- MSE sensitivity, MIMIC-derived k applied to eICU: delta RMSE versus Katz %+0.4f mmol/L overall (95%% CI %+0.4f to %+0.4f) and %+0.4f mmol/L for |delta glucose| >=100 mg/dL (95%% CI %+0.4f to %+0.4f).",
    primary_mse_overall$delta_rmse_adaptive_minus_katz,
    primary_mse_overall$delta_rmse_ci_lower_95,
    primary_mse_overall$delta_rmse_ci_upper_95,
    primary_mse_high$delta_rmse_adaptive_minus_katz,
    primary_mse_high$delta_rmse_ci_lower_95,
    primary_mse_high$delta_rmse_ci_upper_95
  ),
  "",
  "Interpretation: data-adaptive coefficients were database dependent, produced negligible in-sample gains, and did not improve transportable accuracy over Katz 1.6."
)
writeLines(summary_lines, file.path(out_dir, "FINAL_RESULTS.md"), useBytes = TRUE)

print(coefficients)
print(transport)
cat("\nOutputs:", normalizePath(out_dir), "\n")
