options(stringsAsFactors = FALSE)

seed <- 2025L
bootstrap_n <- 2000L
out_dir <- file.path(
  "outputs", "corrected_sodium_rounding_tail_sensitivity_20260801"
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
primary_metric_files <- c(
  "MIMIC-IV" = file.path(
    "outputs", "mimic_corrected_sodium_calibration_final_20260730",
    "table_primary_formula_metrics.csv"
  ),
  "eICU-CRD" = file.path(
    "outputs", "eicu_corrected_sodium_calibration_20260730",
    "table_primary_formula_metrics.csv"
  )
)
primary_paired_files <- c(
  "MIMIC-IV" = file.path(
    "outputs", "mimic_corrected_sodium_calibration_final_20260730",
    "table_paired_formula_comparison.csv"
  ),
  "eICU-CRD" = file.path(
    "outputs", "eicu_corrected_sodium_calibration_20260730",
    "table_paired_formula_comparison.csv"
  )
)
expected_n <- c("MIMIC-IV" = 1539L, "eICU-CRD" = 643L)
expected_large_change_n <- c("MIMIC-IV" = 318L, "eICU-CRD" = 185L)

formula_map <- c(
  "No correction" = "predicted_followup_na_null",
  "Katz 1.6" = "predicted_followup_na_katz",
  "Hillier 2.4" = "predicted_followup_na_hillier"
)
contrasts <- data.frame(
  reference = c("No correction", "No correction", "Katz 1.6"),
  comparator = c("Katz 1.6", "Hillier 2.4", "Hillier 2.4")
)
metric_definitions <- data.frame(
  metric = c("within_2", "within_2_5", "within_3", "over_5", "over_8"),
  rule = c(
    "absolute_error <= 2", "absolute_error < 2.5",
    "absolute_error < 3", "absolute_error > 5", "absolute_error > 8"
  ),
  preferred_direction = c("higher", "higher", "higher", "lower", "lower")
)

read_cohort <- function(database) {
  data <- read.csv(
    cohort_files[[database]], na.strings = c("", "NA"), check.names = FALSE
  )
  data$predicted_followup_na_null <- data$baseline_na
  required <- c(
    "baseline_na", "followup_na", "baseline_glucose", "followup_glucose",
    "delta_glucose", unname(formula_map)
  )
  if (database == "eICU-CRD") required <- c(required, "hospitalid")
  stopifnot(
    nrow(data) == expected_n[[database]],
    !anyNA(data[required])
  )
  data
}

bootstrap_indices <- function(data, database, b = bootstrap_n) {
  set.seed(seed)
  if (database == "MIMIC-IV") {
    return(replicate(
      b,
      sample.int(nrow(data), nrow(data), replace = TRUE),
      simplify = FALSE
    ))
  }
  cluster_rows <- split(seq_len(nrow(data)), data$hospitalid)
  replicate(b, {
    sampled <- sample.int(
      length(cluster_rows), length(cluster_rows), replace = TRUE
    )
    unlist(cluster_rows[sampled], use.names = FALSE)
  }, simplify = FALSE)
}

indicator_matrix <- function(errors, metric) {
  switch(
    metric,
    within_2 = errors <= 2,
    within_2_5 = errors < 2.5,
    within_3 = errors < 3,
    over_5 = errors > 5,
    over_8 = errors > 8,
    stop("Unknown metric: ", metric)
  )
}

analyse_set <- function(data, database, analysis_set) {
  errors <- vapply(
    formula_map,
    function(column) abs(data[[column]] - data$followup_na),
    numeric(nrow(data))
  )
  indices <- bootstrap_indices(data, database)
  bootstrap_unit <- if (database == "MIMIC-IV") "patient" else "hospital"
  n_clusters <- if (database == "MIMIC-IV") {
    nrow(data)
  } else {
    length(unique(data$hospitalid))
  }

  metric_rows <- list()
  paired_rows <- list()
  row_i <- 1L
  pair_i <- 1L
  for (definition_i in seq_len(nrow(metric_definitions))) {
    definition <- metric_definitions[definition_i, ]
    indicators <- indicator_matrix(errors, definition$metric)
    point <- colMeans(indicators)
    boot <- t(vapply(
      indices,
      function(index) colMeans(indicators[index, , drop = FALSE]),
      numeric(length(formula_map))
    ))
    colnames(boot) <- names(formula_map)

    for (formula in names(formula_map)) {
      interval <- quantile(
        boot[, formula], c(0.025, 0.975), names = FALSE
      )
      metric_rows[[row_i]] <- data.frame(
        database = database,
        analysis_set = analysis_set,
        metric = definition$metric,
        rule = definition$rule,
        preferred_direction = definition$preferred_direction,
        formula = formula,
        n = nrow(data),
        bootstrap_unit = bootstrap_unit,
        n_bootstrap_units = n_clusters,
        bootstrap_replicates = bootstrap_n,
        estimate = unname(point[formula]),
        ci_lower_95 = interval[1],
        ci_upper_95 = interval[2]
      )
      row_i <- row_i + 1L
    }

    for (contrast_i in seq_len(nrow(contrasts))) {
      reference <- contrasts$reference[contrast_i]
      comparator <- contrasts$comparator[contrast_i]
      difference <- point[comparator] - point[reference]
      boot_difference <- boot[, comparator] - boot[, reference]
      interval <- quantile(
        boot_difference, c(0.025, 0.975), names = FALSE
      )
      favors_comparator <- if (difference == 0) {
        "tie"
      } else if (definition$preferred_direction == "higher") {
        ifelse(difference > 0, "yes", "no")
      } else {
        ifelse(difference < 0, "yes", "no")
      }
      paired_rows[[pair_i]] <- data.frame(
        database = database,
        analysis_set = analysis_set,
        metric = definition$metric,
        rule = definition$rule,
        preferred_direction = definition$preferred_direction,
        contrast = paste(comparator, "minus", reference),
        reference = reference,
        comparator = comparator,
        n = nrow(data),
        bootstrap_unit = bootstrap_unit,
        n_bootstrap_units = n_clusters,
        bootstrap_replicates = bootstrap_n,
        difference = unname(difference),
        ci_lower_95 = interval[1],
        ci_upper_95 = interval[2],
        point_estimate_favors_comparator = favors_comparator
      )
      pair_i <- pair_i + 1L
    }
  }
  list(
    metrics = do.call(rbind, metric_rows),
    paired = do.call(rbind, paired_rows)
  )
}

paired_mae_set <- function(data, database, analysis_set) {
  set.seed(seed)
  bootstrap_unit <- if (database == "MIMIC-IV") "patient" else "hospital"
  cluster_rows <- if (database == "eICU-CRD") {
    split(seq_len(nrow(data)), data$hospitalid)
  } else {
    NULL
  }
  n_units <- if (database == "MIMIC-IV") nrow(data) else length(cluster_rows)

  do.call(rbind, lapply(seq_len(nrow(contrasts)), function(contrast_i) {
    reference <- contrasts$reference[contrast_i]
    comparator <- contrasts$comparator[contrast_i]
    reference_error <- abs(
      data[[formula_map[[reference]]]] - data$followup_na
    )
    comparator_error <- abs(
      data[[formula_map[[comparator]]]] - data$followup_na
    )
    difference <- comparator_error - reference_error
    boot <- replicate(bootstrap_n, {
      index <- if (database == "MIMIC-IV") {
        sample.int(nrow(data), nrow(data), replace = TRUE)
      } else {
        sampled <- sample.int(
          length(cluster_rows), length(cluster_rows), replace = TRUE
        )
        unlist(cluster_rows[sampled], use.names = FALSE)
      }
      mean(difference[index])
    })
    interval <- quantile(boot, c(0.025, 0.975), names = FALSE)
    data.frame(
      database = database,
      analysis_set = analysis_set,
      contrast = paste(comparator, "MAE minus", reference, "MAE"),
      reference = reference,
      comparator = comparator,
      n = nrow(data),
      bootstrap_unit = bootstrap_unit,
      n_bootstrap_units = n_units,
      bootstrap_replicates = bootstrap_n,
      reference_mae = mean(reference_error),
      comparator_mae = mean(comparator_error),
      mean_difference = mean(difference),
      ci_lower_95 = interval[1],
      ci_upper_95 = interval[2]
    )
  }))
}

quantization_audit <- function(data, database) {
  whole_number <- function(x) abs(x - round(x)) < 1e-8
  no_correction_error <- abs(data$baseline_na - data$followup_na)
  items <- list(
    baseline_na_whole_number = whole_number(data$baseline_na),
    followup_na_whole_number = whole_number(data$followup_na),
    katz_prediction_whole_number = whole_number(
      data$predicted_followup_na_katz
    ),
    hillier_prediction_whole_number = whole_number(
      data$predicted_followup_na_hillier
    ),
    no_correction_abs_error_exact_0 = abs(no_correction_error - 0) < 1e-8,
    no_correction_abs_error_exact_1 = abs(no_correction_error - 1) < 1e-8,
    no_correction_abs_error_exact_2 = abs(no_correction_error - 2) < 1e-8,
    no_correction_abs_error_exact_3 = abs(no_correction_error - 3) < 1e-8,
    no_correction_abs_error_over_3 = no_correction_error > 3
  )
  do.call(rbind, lapply(names(items), function(item) {
    data.frame(
      database = database,
      audit_item = item,
      denominator_n = nrow(data),
      count = sum(items[[item]]),
      proportion = mean(items[[item]])
    )
  }))
}

all_metrics <- list()
all_paired <- list()
all_paired_mae <- list()
all_audits <- list()
cohorts <- list()
result_i <- 1L
for (database in names(cohort_files)) {
  data <- read_cohort(database)
  cohorts[[database]] <- data
  all_audits[[database]] <- quantization_audit(data, database)
  analysis_sets <- list(
    overall = data,
    abs_delta_glucose_ge_100 = data[abs(data$delta_glucose) >= 100, , drop = FALSE]
  )
  stopifnot(
    nrow(analysis_sets$abs_delta_glucose_ge_100) ==
      expected_large_change_n[[database]]
  )
  for (analysis_set in names(analysis_sets)) {
    result <- analyse_set(analysis_sets[[analysis_set]], database, analysis_set)
    all_metrics[[result_i]] <- result$metrics
    all_paired[[result_i]] <- result$paired
    all_paired_mae[[result_i]] <- paired_mae_set(
      analysis_sets[[analysis_set]], database, analysis_set
    )
    result_i <- result_i + 1L
  }
}

threshold_tail_metrics <- do.call(rbind, all_metrics)
threshold_tail_paired <- do.call(rbind, all_paired)
paired_mae_by_analysis_set <- do.call(rbind, all_paired_mae)
sodium_quantization_audit <- do.call(rbind, all_audits)

for (database in names(cohort_files)) {
  observed <- threshold_tail_metrics[
    threshold_tail_metrics$database == database &
      threshold_tail_metrics$analysis_set == "overall" &
      threshold_tail_metrics$metric == "within_2",
    c("formula", "estimate")
  ]
  previous <- read.csv(primary_metric_files[[database]])[
    , c("formula", "within_2")
  ]
  check <- merge(observed, previous, by = "formula", sort = FALSE)
  stopifnot(max(abs(check$estimate - check$within_2)) < 1e-12)

  observed_paired <- paired_mae_by_analysis_set[
    paired_mae_by_analysis_set$database == database &
      paired_mae_by_analysis_set$analysis_set == "overall",
    c("contrast", "mean_difference", "ci_lower_95", "ci_upper_95")
  ]
  previous_paired <- read.csv(primary_paired_files[[database]])[
    , c("contrast", "mean_difference", "ci_lower_95", "ci_upper_95")
  ]
  paired_check <- merge(
    observed_paired, previous_paired, by = "contrast", suffixes = c("", ".old")
  )
  stopifnot(
    nrow(paired_check) == nrow(contrasts),
    max(abs(paired_check$mean_difference - paired_check$mean_difference.old)) < 1e-12,
    max(abs(paired_check$ci_lower_95 - paired_check$ci_lower_95.old)) < 1e-12,
    max(abs(paired_check$ci_upper_95 - paired_check$ci_upper_95.old)) < 1e-12
  )

  no_correction <- threshold_tail_metrics[
    threshold_tail_metrics$database == database &
      threshold_tail_metrics$analysis_set == "overall" &
      threshold_tail_metrics$formula == "No correction" &
      threshold_tail_metrics$metric %in% c("within_2", "within_2_5", "within_3"),
    "estimate"
  ]
  stopifnot(max(no_correction) - min(no_correction) < 1e-12)
}
stopifnot(all(
  sodium_quantization_audit$proportion[
    sodium_quantization_audit$audit_item %in%
      c("baseline_na_whole_number", "followup_na_whole_number")
  ] == 1
))

write.csv(
  sodium_quantization_audit,
  file.path(out_dir, "table_sodium_quantization_audit.csv"),
  row.names = FALSE
)
write.csv(
  threshold_tail_metrics,
  file.path(out_dir, "table_threshold_tail_metrics.csv"),
  row.names = FALSE
)
write.csv(
  threshold_tail_paired,
  file.path(out_dir, "table_threshold_tail_paired_differences.csv"),
  row.names = FALSE
)
write.csv(
  paired_mae_by_analysis_set,
  file.path(out_dir, "table_paired_mae_by_analysis_set.csv"),
  row.names = FALSE
)

manifest <- data.frame(
  item = c(
    "analysis_script", "seed", "bootstrap_replicates",
    "mimic_bootstrap_unit", "eicu_bootstrap_unit", "analysis_sets",
    "rounding_aware_threshold", "additional_accuracy_threshold",
    "tail_thresholds", "paired_mae_analysis_sets",
    "mimic_event_md5", "eicu_event_md5"
  ),
  value = c(
    "R/64_corrected_sodium_rounding_tail_sensitivity.R",
    as.character(seed),
    as.character(bootstrap_n),
    "patient",
    "hospital cluster",
    "overall; absolute delta glucose >=100 mg/dL",
    "absolute error <2.5 mmol/L",
    "absolute error <3 mmol/L",
    "absolute error >5 and >8 mmol/L",
    "overall; absolute delta glucose >=100 mg/dL",
    unname(tools::md5sum(cohort_files[["MIMIC-IV"]])),
    unname(tools::md5sum(cohort_files[["eICU-CRD"]]))
  )
)
write.csv(
  manifest,
  file.path(out_dir, "analysis_manifest.csv"),
  row.names = FALSE
)

cat("Corrected-sodium rounding/tail sensitivity complete\n")
cat("Quantization audit:\n")
print(sodium_quantization_audit)
cat("\nRounding-aware (<2.5) estimates:\n")
print(threshold_tail_metrics[
  threshold_tail_metrics$metric == "within_2_5",
  c("database", "analysis_set", "formula", "estimate", "ci_lower_95", "ci_upper_95")
])
cat("\nTail (>5 and >8) estimates:\n")
print(threshold_tail_metrics[
  threshold_tail_metrics$metric %in% c("over_5", "over_8"),
  c("database", "analysis_set", "metric", "formula", "estimate")
])
cat("\nPaired MAE differences by analysis set:\n")
print(paired_mae_by_analysis_set[
  , c(
    "database", "analysis_set", "contrast", "n", "n_bootstrap_units",
    "mean_difference", "ci_lower_95", "ci_upper_95"
  )
])
