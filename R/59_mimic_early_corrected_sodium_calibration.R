options(stringsAsFactors = FALSE)

set.seed(2025)

out_dir <- file.path(
  "outputs", "mimic_corrected_sodium_calibration_final_20260730"
)
event_path <- file.path(out_dir, "mimic_event_level.csv")
screening_path <- file.path(out_dir, "mimic_screening_level.csv")
bootstrap_n <- 2000L

events <- read.csv(
  event_path,
  na.strings = c("", "NA"),
  check.names = FALSE
)
screening <- read.csv(
  screening_path,
  na.strings = c("", "NA"),
  check.names = FALSE
)

as_bool_strict <- function(x, name) {
  if (is.logical(x)) return(x)
  y <- tolower(trimws(as.character(x)))
  out <- rep(NA, length(y))
  out[y %in% c("t", "true", "1")] <- TRUE
  out[y %in% c("f", "false", "0")] <- FALSE
  if (anyNA(out)) stop("Unrecognized logical value in ", name)
  out
}

event_bool_cols <- intersect(
  c(
    "dka_diagnosis", "hhs_diagnosis", "esrd_or_chronic_dialysis",
    "lab_dka", "lab_hhs",
    "rrt_in_exclusion_window", "any_mapped_fluid_record",
    "strong_sodium_or_osmotic_therapy"
  ),
  names(events)
)
for (nm in event_bool_cols) {
  events[[nm]] <- as_bool_strict(events[[nm]], nm)
}

screen_bool_cols <- intersect(
  c(
    "has_eligible_followup", "rrt_in_exclusion_window",
    "in_final_analysis", "lab_dka", "lab_hhs"
  ),
  names(screening)
)
for (nm in screen_bool_cols) {
  screening[[nm]] <- as_bool_strict(screening[[nm]], nm)
}

core_cols <- c(
  "stay_id", "baseline_na", "baseline_glucose",
  "followup_na", "followup_glucose", "followup_hours",
  "predicted_followup_na_katz", "predicted_followup_na_hillier"
)
stopifnot(
  nrow(events) > 0L,
  !anyDuplicated(events$stay_id),
  !anyNA(events[core_cols]),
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

events$lab_dka_assessable <-
  !is.na(events$baseline_bicarbonate) & !is.na(events$baseline_ph)
lab_dka_check <- events$baseline_glucose >= 250 &
  events$baseline_bicarbonate < 18 & events$baseline_ph < 7.30
lab_hhs_check <- events$baseline_glucose >= 600 &
  events$baseline_effective_osmolality >= 320
stopifnot(all(
  events$lab_dka[events$lab_dka_assessable] ==
    lab_dka_check[events$lab_dka_assessable]
), all(events$lab_hhs == lab_hhs_check))

events$predicted_followup_na_null <- events$baseline_na
events$abs_delta_glucose <- abs(events$delta_glucose)
events$abs_delta_glucose_stratum <- cut(
  events$abs_delta_glucose,
  breaks = c(-Inf, 25, 100, Inf),
  right = FALSE,
  labels = c("<25", "25-99", ">=100")
)
events$isotonic_record_stratum <- ifelse(
  events$isotonic_ml == 0,
  "no_mapped_isotonic_record",
  ifelse(events$isotonic_ml < 1000, ">0-<1000mL", ">=1000mL")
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

bootstrap_metrics <- function(observed, predicted, b = bootstrap_n) {
  n <- length(observed)
  boot <- replicate(b, {
    idx <- sample.int(n, n, replace = TRUE)
    metric_vector(observed[idx], predicted[idx])
  })
  t(apply(
    boot,
    1,
    quantile,
    probs = c(0.025, 0.975),
    na.rm = TRUE,
    names = FALSE
  ))
}

primary_metric_row <- function(data, formula, predicted_col) {
  point <- metric_vector(data$followup_na, data[[predicted_col]])
  ci <- bootstrap_metrics(data$followup_na, data[[predicted_col]])
  data.frame(
    formula = formula,
    n = nrow(data),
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

primary_metrics <- do.call(
  rbind,
  lapply(names(formula_map), function(formula) {
    primary_metric_row(events, formula, formula_map[[formula]])
  })
)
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
set.seed(2025)
lab_crisis_sensitivity <- do.call(
  rbind,
  lapply(names(lab_crisis_sets), function(definition) {
    do.call(rbind, lapply(names(formula_map), function(formula) {
      data.frame(
        sensitivity_definition = definition,
        primary_metric_row(
          lab_crisis_sets[[definition]],
          formula,
          formula_map[[formula]]
        ),
        row.names = NULL
      )
    }))
  })
)
write.csv(
  lab_crisis_sensitivity,
  file.path(out_dir, "table_lab_crisis_sensitivity.csv"),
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
  boot <- replicate(b, {
    idx <- sample.int(nrow(data), nrow(data), replace = TRUE)
    mean(diff[idx])
  })
  data.frame(
    contrast = paste(comparator, "MAE minus", reference, "MAE"),
    n = nrow(data),
    mean_difference = mean(diff),
    ci_lower_95 = unname(quantile(boot, 0.025)),
    ci_upper_95 = unname(quantile(boot, 0.975))
  )
}

set.seed(2025)
paired_comparisons <- do.call(
  rbind,
  list(
    paired_difference(events, "No correction", "Katz 1.6"),
    paired_difference(events, "No correction", "Hillier 2.4"),
    paired_difference(events, "Katz 1.6", "Hillier 2.4")
  )
)
write.csv(
  paired_comparisons,
  file.path(out_dir, "table_paired_formula_comparison.csv"),
  row.names = FALSE
)

bland_altman_row <- function(data, formula, predicted_col,
                             b = bootstrap_n) {
  error <- data[[predicted_col]] - data$followup_na
  delta_glucose_100 <- data$delta_glucose / 100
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
  loa_analytic_half_width <-
    qnorm(0.975) * sd(error) * sqrt(3 / nrow(data))
  boot <- replicate(b, {
    stats(sample.int(nrow(data), nrow(data), replace = TRUE))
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
    bias = point["bias"],
    bias_ci_lower_95 = ci["bias", 1],
    bias_ci_upper_95 = ci["bias", 2],
    loa_lower = point["loa_lower"],
    loa_lower_ci_lower_95 = ci["loa_lower", 1],
    loa_lower_ci_upper_95 = ci["loa_lower", 2],
    loa_lower_analytic_ci_lower_95 =
      point["loa_lower"] - loa_analytic_half_width,
    loa_lower_analytic_ci_upper_95 =
      point["loa_lower"] + loa_analytic_half_width,
    loa_upper = point["loa_upper"],
    loa_upper_ci_lower_95 = ci["loa_upper", 1],
    loa_upper_ci_upper_95 = ci["loa_upper", 2],
    loa_upper_analytic_ci_lower_95 =
      point["loa_upper"] - loa_analytic_half_width,
    loa_upper_analytic_ci_upper_95 =
      point["loa_upper"] + loa_analytic_half_width,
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

stratified_parts <- list(overall = events)
stratified_labels <- data.frame(
  key = "overall",
  subset_type = "overall",
  subset_level = "all",
  stringsAsFactors = FALSE
)

add_strata <- function(data, variable, type) {
  values <- data[[variable]]
  strata_levels <- if (is.factor(values)) {
    levels(droplevels(values))
  } else {
    unique(as.character(values))
  }
  strata_levels <- strata_levels[!is.na(strata_levels)]
  parts <- setNames(
    lapply(strata_levels, function(level) {
      data[as.character(data[[variable]]) == level, , drop = FALSE]
    }),
    paste(type, strata_levels, sep = "::")
  )
  labels <- data.frame(
    key = names(parts),
    subset_type = type,
    subset_level = strata_levels,
    stringsAsFactors = FALSE
  )
  list(parts = parts, labels = labels)
}

for (spec in list(
  c("interval_stratum", "followup_interval"),
  c("baseline_glucose_stratum", "baseline_glucose"),
  c("baseline_na_stratum", "baseline_sodium"),
  c("glucose_direction", "glucose_direction"),
  c("abs_delta_glucose_stratum", "absolute_delta_glucose"),
  c("isotonic_record_stratum", "mapped_isotonic_volume")
)) {
  added <- add_strata(events, spec[1], spec[2])
  stratified_parts <- c(stratified_parts, added$parts)
  stratified_labels <- rbind(stratified_labels, added$labels)
}

sensitivity_parts <- list(
  "delta_glucose::abs_ge_50" =
    events[events$abs_delta_glucose >= 50, , drop = FALSE],
  "delta_glucose::abs_ge_100" =
    events[events$abs_delta_glucose >= 100, , drop = FALSE],
  "strong_therapy::excluded" =
    events[!events$strong_sodium_or_osmotic_therapy, , drop = FALSE],
  "lab_crisis::definite_excluded" =
    lab_crisis_sets$definite_lab_dka_hhs_excluded,
  "lab_crisis::complete_case_excluded" =
    lab_crisis_sets$complete_case_lab_dka_hhs_excluded
)
sensitivity_labels <- data.frame(
  key = names(sensitivity_parts),
  subset_type = c(
    "delta_glucose", "delta_glucose", "strong_therapy",
    "lab_crisis", "lab_crisis"
  ),
  subset_level = c(
    "abs_ge_50", "abs_ge_100", "excluded",
    "definite_excluded", "complete_case_excluded"
  ),
  stringsAsFactors = FALSE
)
stratified_parts <- c(stratified_parts, sensitivity_parts)
stratified_labels <- rbind(stratified_labels, sensitivity_labels)

stratified_metrics <- do.call(
  rbind,
  lapply(seq_len(nrow(stratified_labels)), function(i) {
    key <- stratified_labels$key[i]
    data <- stratified_parts[[key]]
    do.call(
      rbind,
      lapply(names(formula_map), function(formula) {
        simple_metric_row(
          data,
          stratified_labels$subset_type[i],
          stratified_labels$subset_level[i],
          formula,
          formula_map[[formula]]
        )
      })
    )
  })
)
stopifnot(
  all(bland_altman$loa_lower_analytic_ci_lower_95 <= bland_altman$loa_lower),
  all(bland_altman$loa_lower_analytic_ci_upper_95 >= bland_altman$loa_lower),
  all(bland_altman$loa_upper_analytic_ci_lower_95 <= bland_altman$loa_upper),
  all(bland_altman$loa_upper_analytic_ci_upper_95 >= bland_altman$loa_upper),
  identical(
    unique(stratified_metrics$subset_level[
      stratified_metrics$subset_type == "absolute_delta_glucose"
    ]),
    c("<25", "25-99", ">=100")
  )
)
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

empirical_slope_row <- function(data, subset, b = bootstrap_n) {
  x <- data$glucose_drop / 100
  y <- data$delta_na
  if (nrow(data) < 20L || var(x) == 0) return(NULL)
  fit <- lm(y ~ x)
  fit_origin <- lm(y ~ 0 + x)
  boot_slope <- replicate(b, {
    idx <- sample.int(nrow(data), nrow(data), replace = TRUE)
    xb <- x[idx]
    yb <- y[idx]
    if (var(xb) == 0) return(NA_real_)
    unname(coef(lm(yb ~ xb))[2])
  })
  data.frame(
    subset = subset,
    n = nrow(data),
    intercept = unname(coef(fit)[1]),
    slope_per_100mgdl = unname(coef(fit)[2]),
    slope_ci_lower_95 = unname(
      quantile(boot_slope, 0.025, na.rm = TRUE)
    ),
    slope_ci_upper_95 = unname(
      quantile(boot_slope, 0.975, na.rm = TRUE)
    ),
    slope_forced_origin = unname(coef(fit_origin)[1]),
    r_squared = summary(fit)$r.squared
  )
}

slope_sets <- list(
  overall = events,
  abs_delta_glucose_ge_50 =
    events[events$abs_delta_glucose >= 50, , drop = FALSE],
  strong_therapy_excluded =
    events[!events$strong_sodium_or_osmotic_therapy, , drop = FALSE],
  mapped_isotonic_zero =
    events[events$isotonic_ml == 0, , drop = FALSE],
  mapped_isotonic_ge_1000 =
    events[events$isotonic_ml >= 1000, , drop = FALSE]
)
empirical_slopes <- do.call(
  rbind,
  lapply(names(slope_sets), function(name) {
    empirical_slope_row(slope_sets[[name]], name)
  })
)
write.csv(
  empirical_slopes,
  file.path(out_dir, "table_exploratory_empirical_slopes.csv"),
  row.names = FALSE
)

median_iqr <- function(x) {
  q <- quantile(x, c(0.25, 0.50, 0.75), na.rm = TRUE)
  c(q1 = q[1], median = q[2], q3 = q[3])
}

cohort_summary <- data.frame(
  n = nrow(events),
  age_median = median(events$age),
  age_q1 = quantile(events$age, 0.25),
  age_q3 = quantile(events$age, 0.75),
  male_n = sum(toupper(events$gender) == "M"),
  male_pct = mean(toupper(events$gender) == "M"),
  baseline_na_median = median(events$baseline_na),
  baseline_na_q1 = quantile(events$baseline_na, 0.25),
  baseline_na_q3 = quantile(events$baseline_na, 0.75),
  baseline_glucose_median = median(events$baseline_glucose),
  baseline_glucose_q1 = quantile(events$baseline_glucose, 0.25),
  baseline_glucose_q3 = quantile(events$baseline_glucose, 0.75),
  followup_hours_median = median(events$followup_hours),
  followup_hours_q1 = quantile(events$followup_hours, 0.25),
  followup_hours_q3 = quantile(events$followup_hours, 0.75),
  glucose_drop_median = median(events$glucose_drop),
  glucose_drop_q1 = quantile(events$glucose_drop, 0.25),
  glucose_drop_q3 = quantile(events$glucose_drop, 0.75),
  measured_na_change_median = median(events$delta_na),
  measured_na_change_q1 = quantile(events$delta_na, 0.25),
  measured_na_change_q3 = quantile(events$delta_na, 0.75),
  lab_dka_assessable_n = sum(events$lab_dka_assessable),
  lab_dka_indeterminate_n = sum(!events$lab_dka_assessable),
  strong_therapy_n = sum(events$strong_sodium_or_osmotic_therapy),
  strong_therapy_pct = mean(events$strong_sodium_or_osmotic_therapy),
  mapped_isotonic_ge_1000_n = sum(events$isotonic_ml >= 1000),
  mapped_isotonic_ge_1000_pct = mean(events$isotonic_ml >= 1000),
  hospital_death_n = sum(events$hospital_expire_flag == 1),
  hospital_death_pct = mean(events$hospital_expire_flag == 1)
)
write.csv(
  cohort_summary,
  file.path(out_dir, "table_cohort_summary.csv"),
  row.names = FALSE
)

selection_row <- function(data, label) {
  data.frame(
    group = label,
    n = nrow(data),
    age_median = median(data$age),
    male_pct = mean(toupper(data$gender) == "M"),
    baseline_na_median = median(data$baseline_na),
    baseline_glucose_median = median(data$baseline_glucose),
    first_day_sofa_median = if (all(is.na(data$first_day_sofa))) {
      NA_real_
    } else {
      median(data$first_day_sofa, na.rm = TRUE)
    },
    hospital_death_pct = mean(data$hospital_expire_flag == 1)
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
      post_exclusion_eligible_n = nrow(screening),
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
    "primary_pairing", "main_delta_glucose_rule",
    "comparison_models", "delta_glucose_strata",
    "bland_altman_inference", "lab_crisis_sensitivities",
    "empirical_slope_role"
  ),
  value = c(
    "R/59_mimic_early_corrected_sodium_calibration.R",
    "2025",
    as.character(bootstrap_n),
    "one baseline plus first follow-up >2h and <=6h",
    "none",
    "baseline sodium without correction, Katz 1.6, Hillier 2.4",
    "absolute change <25, 25-99, >=100 mg/dL",
    paste(
      "percentile-bootstrap 95% CI for bias and limits of agreement,",
      "with conventional analytic LoA CI reported in parallel;",
      "prediction error regressed on delta glucose per 100 mg/dL"
    ),
    paste(
      "no imputation; report two lab-crisis sensitivities:",
      "exclude definite lab DKA/HHS while retaining DKA-indeterminate cases,",
      "and a stricter complete-laboratory-case analysis requiring",
      "observed bicarbonate and pH"
    ),
    "exploratory supplement only"
  )
)
write.csv(
  manifest,
  file.path(out_dir, "analysis_manifest.csv"),
  row.names = FALSE
)

cat(
  "MIMIC early corrected-sodium calibration complete\n",
  "N =", nrow(events), "\n",
  "Primary metrics:\n"
)
print(primary_metrics)
cat("\nPaired MAE comparisons:\n")
print(paired_comparisons)
cat("\nBland-Altman and proportional-bias results:\n")
print(bland_altman)
cat("\nExploratory empirical slopes:\n")
print(empirical_slopes)
