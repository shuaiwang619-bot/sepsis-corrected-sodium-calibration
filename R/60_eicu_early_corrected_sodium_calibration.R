options(stringsAsFactors = FALSE)

set.seed(2025)

out_dir <- file.path(
  "outputs", "eicu_corrected_sodium_calibration_20260730"
)
events <- read.csv(
  file.path(out_dir, "eicu_event_level.csv"),
  na.strings = c("", "NA"),
  check.names = FALSE
)
screening <- read.csv(
  file.path(out_dir, "eicu_screening_level.csv"),
  na.strings = c("", "NA"),
  check.names = FALSE
)
bootstrap_n <- 2000L

as_bool_strict <- function(x, name) {
  if (is.logical(x)) return(x)
  y <- tolower(trimws(as.character(x)))
  out <- rep(NA, length(y))
  out[y %in% c("t", "true", "1")] <- TRUE
  out[y %in% c("f", "false", "0")] <- FALSE
  if (anyNA(out)) stop("Unrecognized logical value in ", name)
  out
}

for (nm in intersect(
  c(
    "dka_diagnosis", "hhs_diagnosis", "esrd_or_chronic_dialysis",
    "lab_dka_assessable", "lab_dka", "lab_hhs",
    "rrt_in_exclusion_window",
    "hospital_death"
  ),
  names(events)
)) {
  events[[nm]] <- as_bool_strict(events[[nm]], nm)
}

for (nm in intersect(
  c(
    "dka_diagnosis", "hhs_diagnosis", "esrd_or_chronic_dialysis",
    "lab_dka_assessable", "lab_dka", "lab_hhs",
    "has_eligible_followup",
    "rrt_in_exclusion_window", "in_final_analysis",
    "hospital_death"
  ),
  names(screening)
)) {
  screening[[nm]] <- as_bool_strict(screening[[nm]], nm)
}

core_cols <- c(
  "patientunitstayid", "uniquepid", "hospitalid",
  "baseline_na", "baseline_glucose",
  "followup_na", "followup_glucose", "followup_hours",
  "baseline_sodium_rows_at_offset", "baseline_glucose_rows_at_offset",
  "followup_sodium_rows_at_offset", "followup_glucose_rows_at_offset",
  "predicted_followup_na_katz", "predicted_followup_na_hillier"
)
stopifnot(
  nrow(events) > 0L,
  !anyDuplicated(events$patientunitstayid),
  !anyDuplicated(events$uniquepid),
  !anyNA(events[core_cols]),
  length(unique(events$hospitalid)) > 1L,
  all(events$baseline_glucose >= 180),
  all(events$followup_hours > 2 & events$followup_hours <= 6),
  all(!events$rrt_in_exclusion_window),
  all(!events$dka_diagnosis),
  all(!events$hhs_diagnosis),
  all(!events$esrd_or_chronic_dialysis)
)

katz_check <- events$baseline_na +
  1.6 * (events$baseline_glucose - events$followup_glucose) / 100
hillier_check <- events$baseline_na +
  2.4 * (events$baseline_glucose - events$followup_glucose) / 100
stopifnot(
  max(abs(katz_check - events$predicted_followup_na_katz)) < 1e-8,
  max(abs(hillier_check - events$predicted_followup_na_hillier)) < 1e-8
)

lab_dka_assessable_check <-
  !is.na(events$baseline_bicarbonate) & !is.na(events$baseline_ph)
lab_dka_check <- events$baseline_glucose >= 250 &
  events$baseline_bicarbonate < 18 & events$baseline_ph < 7.30
lab_hhs_check <- events$baseline_glucose >= 600 &
  events$baseline_effective_osmolality >= 320
stopifnot(
  all(events$lab_dka_assessable == lab_dka_assessable_check),
  all(
    events$lab_dka[events$lab_dka_assessable] ==
      lab_dka_check[events$lab_dka_assessable]
  ),
  all(events$lab_hhs == lab_hhs_check)
)

events$predicted_followup_na_null <- events$baseline_na
events$abs_delta_glucose <- abs(events$delta_glucose)
events$abs_delta_glucose_stratum <- cut(
  events$abs_delta_glucose,
  breaks = c(-Inf, 25, 100, Inf),
  right = FALSE,
  labels = c("<25", "25-99", ">=100")
)
stopifnot(
  max(abs(events$predicted_followup_na_null - events$baseline_na)) < 1e-8,
  !anyNA(events$abs_delta_glucose_stratum)
)

metric_vector <- function(observed, predicted) {
  error <- predicted - observed
  c(
    bias = mean(error),
    mae = mean(abs(error)),
    rmse = sqrt(mean(error^2)),
    within_2 = mean(abs(error) <= 2)
  )
}

cluster_boot_index <- function(cluster_rows) {
  sampled <- sample.int(
    length(cluster_rows), length(cluster_rows), replace = TRUE
  )
  unlist(cluster_rows[sampled], use.names = FALSE)
}

bootstrap_metrics <- function(observed, predicted, cluster,
                              b = bootstrap_n) {
  cluster_rows <- split(seq_along(observed), cluster)
  boot <- replicate(b, {
    idx <- cluster_boot_index(cluster_rows)
    metric_vector(observed[idx], predicted[idx])
  })
  t(apply(
    boot,
    1,
    quantile,
    probs = c(0.025, 0.975),
    names = FALSE
  ))
}

metric_row <- function(data, formula, predicted_col) {
  point <- metric_vector(data$followup_na, data[[predicted_col]])
  ci <- bootstrap_metrics(
    data$followup_na, data[[predicted_col]], data$hospitalid
  )
  data.frame(
    formula = formula,
    n = nrow(data),
    bootstrap_unit = "hospital",
    bias = point["bias"],
    bias_ci_lower = ci["bias", 1],
    bias_ci_upper = ci["bias", 2],
    mae = point["mae"],
    mae_ci_lower = ci["mae", 1],
    mae_ci_upper = ci["mae", 2],
    rmse = point["rmse"],
    rmse_ci_lower = ci["rmse", 1],
    rmse_ci_upper = ci["rmse", 2],
    within_2 = point["within_2"],
    within_2_ci_lower = ci["within_2", 1],
    within_2_ci_upper = ci["within_2", 2],
    row.names = NULL
  )
}

formula_map <- c(
  "No correction" = "predicted_followup_na_null",
  "Katz 1.6" = "predicted_followup_na_katz",
  "Hillier 2.4" = "predicted_followup_na_hillier"
)

metrics_for <- function(data) {
  do.call(
    rbind,
    lapply(names(formula_map), function(formula) {
      metric_row(data, formula, formula_map[[formula]])
    })
  )
}

primary_metrics <- metrics_for(events)
write.csv(
  primary_metrics,
  file.path(out_dir, "table_primary_formula_metrics.csv"),
  row.names = FALSE
)

lab_crisis_sets <- list(
  definite_lab_dka_hhs_excluded = events[
    !(events$lab_dka_assessable & events$lab_dka) & !events$lab_hhs,
    ,
    drop = FALSE
  ],
  complete_case_lab_dka_hhs_excluded = events[
    events$lab_dka_assessable & !events$lab_dka & !events$lab_hhs,
    ,
    drop = FALSE
  ]
)
stopifnot(
  nrow(lab_crisis_sets$definite_lab_dka_hhs_excluded) >=
    nrow(lab_crisis_sets$complete_case_lab_dka_hhs_excluded),
  all(!lab_crisis_sets$definite_lab_dka_hhs_excluded$lab_hhs),
  all(!(
    lab_crisis_sets$definite_lab_dka_hhs_excluded$lab_dka_assessable &
      lab_crisis_sets$definite_lab_dka_hhs_excluded$lab_dka
  )),
  all(lab_crisis_sets$complete_case_lab_dka_hhs_excluded$lab_dka_assessable),
  all(!lab_crisis_sets$complete_case_lab_dka_hhs_excluded$lab_dka),
  all(!lab_crisis_sets$complete_case_lab_dka_hhs_excluded$lab_hhs)
)
set.seed(2025)
lab_crisis_sensitivity <- do.call(
  rbind,
  lapply(names(lab_crisis_sets), function(definition) {
    data.frame(
      sensitivity_definition = definition,
      metrics_for(lab_crisis_sets[[definition]]),
      row.names = NULL
    )
  })
)
write.csv(
  lab_crisis_sensitivity,
  file.path(out_dir, "table_lab_crisis_sensitivity.csv"),
  row.names = FALSE
)

single_row_pairs <- events[
  events$baseline_sodium_rows_at_offset == 1 &
    events$baseline_glucose_rows_at_offset == 1 &
    events$followup_sodium_rows_at_offset == 1 &
    events$followup_glucose_rows_at_offset == 1,
  ,
  drop = FALSE
]
stopifnot(nrow(single_row_pairs) > 0L)
single_row_metrics <- metrics_for(single_row_pairs)
write.csv(
  single_row_metrics,
  file.path(out_dir, "table_single_row_offset_sensitivity.csv"),
  row.names = FALSE
)

paired_difference <- function(data, reference, comparator,
                              b = bootstrap_n) {
  reference_error <- abs(
    data[[formula_map[[reference]]]] - data$followup_na
  )
  comparator_error <- abs(
    data[[formula_map[[comparator]]]] - data$followup_na
  )
  diff <- comparator_error - reference_error
  cluster_rows <- split(seq_len(nrow(data)), data$hospitalid)
  boot <- replicate(b, {
    idx <- cluster_boot_index(cluster_rows)
    mean(diff[idx])
  })
  data.frame(
    contrast = paste(comparator, "MAE minus", reference, "MAE"),
    n = nrow(data),
    bootstrap_unit = "hospital",
    mean_difference = mean(diff),
    ci_lower_95 = unname(quantile(boot, 0.025)),
    ci_upper_95 = unname(quantile(boot, 0.975))
  )
}

set.seed(2025)
paired_comparison <- do.call(
  rbind,
  list(
    paired_difference(events, "No correction", "Katz 1.6"),
    paired_difference(events, "No correction", "Hillier 2.4"),
    paired_difference(events, "Katz 1.6", "Hillier 2.4")
  )
)
write.csv(
  paired_comparison,
  file.path(out_dir, "table_paired_formula_comparison.csv"),
  row.names = FALSE
)
single_row_paired_comparison <- do.call(
  rbind,
  list(
    paired_difference(single_row_pairs, "No correction", "Katz 1.6"),
    paired_difference(single_row_pairs, "No correction", "Hillier 2.4"),
    paired_difference(single_row_pairs, "Katz 1.6", "Hillier 2.4")
  )
)
write.csv(
  single_row_paired_comparison,
  file.path(out_dir, "table_single_row_offset_paired_comparison.csv"),
  row.names = FALSE
)

bland_altman_row <- function(data, formula, predicted_col,
                             b = bootstrap_n) {
  error <- data[[predicted_col]] - data$followup_na
  delta_glucose_100 <- data$delta_glucose / 100
  cluster_rows <- split(seq_len(nrow(data)), data$hospitalid)
  stats <- function(index) {
    current_error <- error[index]
    current_glucose <- delta_glucose_100[index]
    slope <- if (var(current_glucose) == 0) {
      NA_real_
    } else {
      unname(coef(lm(current_error ~ current_glucose))[2])
    }
    bias <- mean(current_error)
    error_sd <- sd(current_error)
    c(
      bias = bias,
      loa_lower = bias - 1.96 * error_sd,
      loa_upper = bias + 1.96 * error_sd,
      proportional_bias_slope = slope
    )
  }
  point <- stats(seq_len(nrow(data)))
  boot <- replicate(b, {
    stats(cluster_boot_index(cluster_rows))
  })
  ci <- t(apply(
    boot,
    1,
    quantile,
    probs = c(0.025, 0.975),
    na.rm = TRUE,
    names = FALSE
  ))
  data.frame(
    formula = formula,
    n = nrow(data),
    bootstrap_unit = "hospital",
    bias = point["bias"],
    bias_ci_lower_95 = ci["bias", 1],
    bias_ci_upper_95 = ci["bias", 2],
    loa_lower = point["loa_lower"],
    loa_lower_ci_lower_95 = ci["loa_lower", 1],
    loa_lower_ci_upper_95 = ci["loa_lower", 2],
    loa_upper = point["loa_upper"],
    loa_upper_ci_lower_95 = ci["loa_upper", 1],
    loa_upper_ci_upper_95 = ci["loa_upper", 2],
    proportional_bias_slope_per_100mgdl_delta_glucose =
      point["proportional_bias_slope"],
    slope_ci_lower_95 = ci["proportional_bias_slope", 1],
    slope_ci_upper_95 = ci["proportional_bias_slope", 2],
    row.names = NULL
  )
}

set.seed(2025)
bland_altman <- do.call(
  rbind,
  lapply(names(formula_map), function(formula) {
    bland_altman_row(events, formula, formula_map[[formula]])
  })
)
write.csv(
  bland_altman,
  file.path(out_dir, "table_bland_altman_proportional_bias.csv"),
  row.names = FALSE
)

simple_metric_row <- function(data, subset_type, subset_level,
                              formula, predicted_col) {
  if (nrow(data) == 0L) return(NULL)
  point <- metric_vector(data$followup_na, data[[predicted_col]])
  data.frame(
    subset_type = subset_type,
    subset_level = subset_level,
    formula = formula,
    n = nrow(data),
    bias = point["bias"],
    mae = point["mae"],
    rmse = point["rmse"],
    within_2 = point["within_2"],
    row.names = NULL
  )
}

stratified_metrics <- list()
append_metrics <- function(data, type, level) {
  do.call(
    rbind,
    lapply(names(formula_map), function(formula) {
      simple_metric_row(
        data, type, level, formula, formula_map[[formula]]
      )
    })
  )
}

stratified_metrics[[1]] <- append_metrics(events, "overall", "all")
for (spec in list(
  c("baseline_glucose_stratum", "baseline_glucose"),
  c("baseline_na_stratum", "baseline_sodium"),
  c("interval_stratum", "followup_interval"),
  c("glucose_direction", "glucose_direction"),
  c("abs_delta_glucose_stratum", "absolute_delta_glucose"),
  c("sepsis_source", "sepsis_source")
)) {
  values <- unique(as.character(events[[spec[1]]]))
  values <- values[!is.na(values)]
  for (value in values) {
    data <- events[
      as.character(events[[spec[1]]]) == value,
      ,
      drop = FALSE
    ]
    stratified_metrics[[length(stratified_metrics) + 1L]] <-
      append_metrics(data, spec[2], value)
  }
}
stratified_metrics[[length(stratified_metrics) + 1L]] <-
  append_metrics(
    lab_crisis_sets$definite_lab_dka_hhs_excluded,
    "lab_crisis",
    "definite_excluded"
  )
stratified_metrics[[length(stratified_metrics) + 1L]] <-
  append_metrics(
    lab_crisis_sets$complete_case_lab_dka_hhs_excluded,
    "lab_crisis",
    "complete_case_excluded"
  )
stratified_metrics[[length(stratified_metrics) + 1L]] <-
  append_metrics(single_row_pairs, "offset_multiplicity", "all_single_row")
stratified_metrics <- do.call(rbind, stratified_metrics)
write.csv(
  stratified_metrics,
  file.path(out_dir, "table_stratified_formula_metrics.csv"),
  row.names = FALSE
)
write.csv(
  stratified_metrics[
    stratified_metrics$subset_type == "absolute_delta_glucose",
    ,
    drop = FALSE
  ],
  file.path(out_dir, "table_absolute_delta_glucose_strata.csv"),
  row.names = FALSE
)

cohort_summary <- data.frame(
  n = nrow(events),
  hospitals_n = length(unique(events$hospitalid)),
  age_median = median(events$age),
  age_q1 = quantile(events$age, 0.25),
  age_q3 = quantile(events$age, 0.75),
  male_n = sum(toupper(events$gender) == "MALE", na.rm = TRUE),
  male_pct = mean(toupper(events$gender) == "MALE", na.rm = TRUE),
  baseline_na_median = median(events$baseline_na),
  baseline_na_q1 = quantile(events$baseline_na, 0.25),
  baseline_na_q3 = quantile(events$baseline_na, 0.75),
  baseline_glucose_median = median(events$baseline_glucose),
  baseline_glucose_q1 = quantile(events$baseline_glucose, 0.25),
  baseline_glucose_q3 = quantile(events$baseline_glucose, 0.75),
  followup_hours_median = median(events$followup_hours),
  glucose_drop_median = median(events$glucose_drop),
  delta_na_median = median(events$delta_na),
  apache_score_median = median(events$apache_score, na.rm = TRUE),
  lab_dka_assessable_n = sum(events$lab_dka_assessable),
  lab_dka_indeterminate_n = sum(!events$lab_dka_assessable),
  hospital_death_n = sum(events$hospital_death),
  hospital_death_pct = mean(events$hospital_death),
  single_row_offset_n = nrow(single_row_pairs),
  single_row_offset_pct = nrow(single_row_pairs) / nrow(events)
)
write.csv(
  cohort_summary,
  file.path(out_dir, "table_cohort_summary.csv"),
  row.names = FALSE
)

safe_median <- function(x) {
  if (all(is.na(x))) NA_real_ else median(x, na.rm = TRUE)
}

selection_row <- function(data, label) {
  data.frame(
    group = label,
    n = nrow(data),
    age_median = safe_median(data$age),
    male_pct = mean(toupper(data$gender) == "MALE", na.rm = TRUE),
    baseline_na_median = safe_median(data$baseline_na),
    baseline_glucose_median = safe_median(data$baseline_glucose),
    apache_score_median = safe_median(data$apache_score),
    hospital_death_pct = mean(data$hospital_death)
  )
}

selection_table <- rbind(
  selection_row(
    screening[screening$has_eligible_followup, , drop = FALSE],
    "eligible_2_to_6h_followup"
  ),
  selection_row(
    screening[!screening$has_eligible_followup, , drop = FALSE],
    "no_eligible_2_to_6h_followup"
  ),
  selection_row(
    screening[screening$in_final_analysis, , drop = FALSE],
    "final_analysis"
  )
)
write.csv(
  selection_table,
  file.path(out_dir, "table_followup_selection.csv"),
  row.names = FALSE
)

stopifnot(sum(screening$in_final_analysis) == nrow(events))
selection_bounds <- do.call(
  rbind,
  lapply(names(formula_map), function(formula) {
    hit_n <- sum(
      abs(events[[formula_map[[formula]]]] - events$followup_na) <= 2
    )
    missing_n <- nrow(screening) - nrow(events)
    data.frame(
      formula = formula,
      baseline_eligible_n = nrow(screening),
      observed_final_n = nrow(events),
      unavailable_or_excluded_n = missing_n,
      observed_within_2 = hit_n / nrow(events),
      worst_case_within_2 = hit_n / nrow(screening),
      best_case_within_2 =
        (hit_n + missing_n) / nrow(screening)
    )
  })
)
write.csv(
  selection_bounds,
  file.path(out_dir, "table_selection_bounds.csv"),
  row.names = FALSE
)

plot_data <- do.call(
  rbind,
  lapply(names(formula_map), function(formula) {
    data.frame(
      formula = formula,
      observed = events$followup_na,
      predicted = events[[formula_map[[formula]]]],
      row.names = NULL
    )
  })
)
plot_data$mean_na <- (plot_data$observed + plot_data$predicted) / 2
plot_data$error <- plot_data$predicted - plot_data$observed

png(
  file.path(out_dir, "figure_bland_altman.png"),
  width = 2100,
  height = 2700,
  res = 300
)
par(mfrow = c(length(formula_map), 1), mar = c(4, 4, 3, 1))
for (formula in names(formula_map)) {
  data <- plot_data[plot_data$formula == formula, , drop = FALSE]
  limits <- bland_altman[
    bland_altman$formula == formula,
    ,
    drop = FALSE
  ]
  plot(
    data$mean_na,
    data$error,
    pch = 16,
    col = "#00000040",
    xlab = "Mean predicted and observed sodium (mmol/L)",
    ylab = "Prediction error (mmol/L)",
    main = formula
  )
  abline(h = limits$bias, col = "#D55E00", lwd = 2)
  abline(
    h = c(limits$loa_lower, limits$loa_upper),
    col = "#0072B2",
    lty = 2
  )
}
dev.off()

png(
  file.path(out_dir, "figure_predicted_vs_observed.png"),
  width = 3300,
  height = 1400,
  res = 300
)
par(mfrow = c(1, length(formula_map)), mar = c(4, 4, 3, 1))
for (formula in names(formula_map)) {
  data <- plot_data[plot_data$formula == formula, , drop = FALSE]
  plot(
    data$observed,
    data$predicted,
    pch = 16,
    col = "#00000040",
    asp = 1,
    xlab = "Observed follow-up sodium (mmol/L)",
    ylab = "Predicted follow-up sodium (mmol/L)",
    main = formula
  )
  abline(0, 1, lty = 2)
}
dev.off()

manifest <- data.frame(
  item = c(
    "analysis_script", "seed", "bootstrap_replicates",
    "bootstrap_unit", "sepsis_definition", "sepsis_denominator",
    "pairing", "offset_multiplicity_sensitivity", "primary_pairing",
    "comparison_models", "delta_glucose_strata",
    "bland_altman_inference", "lab_crisis_sensitivity",
    "fluid_or_slope_analysis"
  ),
  value = c(
    "R/60_eicu_early_corrected_sodium_calibration.R",
    "2025",
    as.character(bootstrap_n),
    "hospital",
    "explicit admission-time diagnosis; not Sepsis-3",
    "first qualifying adult ICU stay per uniquepid",
    "equal central-lab offset proxy; no specimen_id",
    "one sodium row and one glucose row at both baseline and follow-up",
    "one baseline plus first follow-up >2h and <=6h",
    "baseline sodium without correction, Katz 1.6, Hillier 2.4",
    "absolute change <25, 25-99, >=100 mg/dL",
    paste(
      "hospital-cluster bootstrap 95% CI for bias and limits of agreement;",
      "prediction error regressed on delta glucose per 100 mg/dL"
    ),
    paste(
      "exclude definite lab DKA/HHS while retaining DKA-indeterminate;",
      "repeat in complete bicarbonate+pH cases"
    ),
    "proportional-bias slope is diagnostic only; fluid analysis not performed"
  )
)
write.csv(
  manifest,
  file.path(out_dir, "analysis_manifest.csv"),
  row.names = FALSE
)

cat(
  "eICU early corrected-sodium calibration complete\n",
  "N =", nrow(events), "\n",
  "Hospitals =", length(unique(events$hospitalid)), "\n",
  "Primary metrics:\n"
)
print(primary_metrics)
cat("\nPaired MAE comparisons:\n")
print(paired_comparison)
cat("\nSingle-row-offset sensitivity metrics:\n")
print(single_row_metrics)
cat("\nBland-Altman and proportional-bias results:\n")
print(bland_altman)
