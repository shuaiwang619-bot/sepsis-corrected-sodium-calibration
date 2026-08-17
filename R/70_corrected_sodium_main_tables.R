options(stringsAsFactors = FALSE)

seed <- 2025L
bootstrap_n <- 2000L
set.seed(seed)

out_dir <- file.path("outputs", "corrected_sodium_tables_work_20260805")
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
formula_columns <- c(
  "No correction" = "baseline_na",
  "Katz 1.6" = "predicted_followup_na_katz",
  "Hillier 2.4" = "predicted_followup_na_hillier"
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

read_cohort <- function(database) {
  data <- read.csv(
    cohort_files[[database]], na.strings = c("", "NA"), check.names = FALSE
  )
  id <- if (database == "MIMIC-IV") "stay_id" else "patientunitstayid"
  required <- c(
    id, "age", "gender", "baseline_na", "baseline_glucose",
    "followup_na", "followup_glucose", "followup_hours", "delta_glucose",
    unname(formula_columns)
  )
  stopifnot(
    nrow(data) == expected_n[[database]],
    !anyDuplicated(data[[id]]),
    !anyNA(data[required]),
    all(data$baseline_glucose >= 180),
    all(data$followup_hours > 2 & data$followup_hours <= 6)
  )
  katz <- data$baseline_na +
    1.6 * (data$baseline_glucose - data$followup_glucose) / 100
  hillier <- data$baseline_na +
    2.4 * (data$baseline_glucose - data$followup_glucose) / 100
  stopifnot(
    max(abs(katz - data$predicted_followup_na_katz)) < 1e-8,
    max(abs(hillier - data$predicted_followup_na_hillier)) < 1e-8
  )
  data
}

cohorts <- lapply(names(cohort_files), read_cohort)
names(cohorts) <- names(cohort_files)

fmt_num <- function(x, digits = 1L) {
  formatC(x, format = "f", digits = digits, big.mark = ",")
}

fmt_median_iqr <- function(x, total, digits = 1L) {
  available <- sum(!is.na(x))
  q <- quantile(x, c(0.25, 0.5, 0.75), na.rm = TRUE, names = FALSE)
  shown <- paste0(
    fmt_num(q[2], digits), " [", fmt_num(q[1], digits), "-",
    fmt_num(q[3], digits), "]"
  )
  if (available < total) {
    shown <- paste0(shown, " (n=", format(available, big.mark = ","), ")")
  }
  shown
}

fmt_n_pct <- function(flag) {
  n <- sum(flag, na.rm = TRUE)
  total <- sum(!is.na(flag))
  paste0(format(n, big.mark = ","), " (", fmt_num(100 * n / total, 1), ")")
}

table1_value <- function(database, key) {
  data <- cohorts[[database]]
  n <- nrow(data)
  switch(
    key,
    age = fmt_median_iqr(data$age, n, 0),
    male = fmt_n_pct(toupper(trimws(data$gender)) %in% c("M", "MALE")),
    baseline_na = fmt_median_iqr(data$baseline_na, n, 0),
    baseline_glucose = fmt_median_iqr(data$baseline_glucose, n, 0),
    baseline_bicarbonate = fmt_median_iqr(data$baseline_bicarbonate, n, 0),
    baseline_ph = fmt_median_iqr(data$baseline_ph, n, 2),
    baseline_effective_osmolality = fmt_median_iqr(
      data$baseline_effective_osmolality, n, 1
    ),
    sofa = if (database == "MIMIC-IV") {
      fmt_median_iqr(data$first_day_sofa, n, 0)
    } else {
      "-"
    },
    apache = if (database == "eICU-CRD") {
      fmt_median_iqr(data$apache_score, n, 0)
    } else {
      "-"
    },
    followup_hours = fmt_median_iqr(data$followup_hours, n, 2),
    followup_na = fmt_median_iqr(data$followup_na, n, 0),
    followup_na_lt_135 = fmt_n_pct(data$followup_na < 135),
    followup_na_135_145 = fmt_n_pct(
      data$followup_na >= 135 & data$followup_na <= 145
    ),
    followup_na_gt_145 = fmt_n_pct(data$followup_na > 145),
    followup_glucose = fmt_median_iqr(data$followup_glucose, n, 1),
    abs_delta_glucose = fmt_median_iqr(abs(data$delta_glucose), n, 1),
    glucose_decreased = fmt_n_pct(data$delta_glucose < 0),
    high_change = fmt_n_pct(abs(data$delta_glucose) >= 100),
    hospital_death = {
      death <- if (database == "MIMIC-IV") {
        data$hospital_expire_flag == 1
      } else {
        as_bool_strict(data$hospital_death, "hospital_death")
      }
      fmt_n_pct(death)
    }
  )
}

t1_spec <- data.frame(
  row_order = seq_len(19L),
  characteristic = c(
    "Age, years", "Male sex", "Baseline sodium, mmol/L",
    "Baseline glucose, mg/dL", "Baseline bicarbonate, mmol/L",
    "Baseline pH", "Baseline effective osmolality, mOsm/kg",
    "First-day SOFA score", "APACHE IVa score", "Follow-up interval, h",
    "Follow-up sodium, mmol/L", "  <135 mmol/L, n (%)",
    "  135-145 mmol/L, n (%)", "  >145 mmol/L, n (%)",
    "Follow-up glucose, mg/dL",
    "Absolute glucose change, mg/dL", "Glucose decreased from baseline",
    "Absolute glucose change ≥100 mg/dL", "In-hospital death"
  ),
  key = c(
    "age", "male", "baseline_na", "baseline_glucose",
    "baseline_bicarbonate", "baseline_ph", "baseline_effective_osmolality",
    "sofa", "apache", "followup_hours", "followup_na",
    "followup_na_lt_135", "followup_na_135_145", "followup_na_gt_145",
    "followup_glucose",
    "abs_delta_glucose", "glucose_decreased", "high_change", "hospital_death"
  )
)
table1 <- t1_spec
table1$`MIMIC-IV (N=1,539)` <- vapply(
  table1$key, function(key) table1_value("MIMIC-IV", key), character(1)
)
table1$`eICU-CRD (N=643)` <- vapply(
  table1$key, function(key) table1_value("eICU-CRD", key), character(1)
)
table1$key <- NULL

read_result <- function(path, database) {
  result <- read.csv(path, check.names = FALSE)
  result$database <- database
  result
}

result_dirs <- c(
  "MIMIC-IV" = file.path(
    "outputs", "mimic_corrected_sodium_calibration_final_20260730"
  ),
  "eICU-CRD" = file.path(
    "outputs", "eicu_corrected_sodium_calibration_20260730"
  )
)

t2_core_rows <- list()
row_i <- 1L
for (database in names(result_dirs)) {
  primary <- read_result(
    file.path(result_dirs[[database]], "table_primary_formula_metrics.csv"),
    database
  )
  paired <- read_result(
    file.path(result_dirs[[database]], "table_paired_formula_comparison.csv"),
    database
  )
  ba <- read_result(
    file.path(
      result_dirs[[database]], "table_bland_altman_proportional_bias.csv"
    ),
    database
  )
  data <- cohorts[[database]]
  for (formula in names(formula_columns)) {
    p <- primary[primary$formula == formula, , drop = FALSE]
    b <- ba[ba$formula == formula, , drop = FALSE]
    stopifnot(nrow(p) == 1L, nrow(b) == 1L, p$n == nrow(data))
    error <- data[[formula_columns[[formula]]]] - data$followup_na
    stopifnot(
      abs(mean(error) - p$bias) < 1e-10,
      abs(mean(abs(error)) - p$mae) < 1e-10,
      abs(sqrt(mean(error^2)) - p$rmse) < 1e-10,
      abs(p$bias - b$bias) < 1e-10
    )
    if (formula == "No correction") {
      delta <- c(NA_real_, NA_real_, NA_real_)
    } else {
      contrast <- paste0(formula, " MAE minus No correction MAE")
      q <- paired[paired$contrast == contrast, , drop = FALSE]
      stopifnot(nrow(q) == 1L)
      delta <- c(q$mean_difference, q$ci_lower_95, q$ci_upper_95)
    }
    t2_core_rows[[row_i]] <- data.frame(
      database = database,
      formula = formula,
      n = nrow(data),
      bias = p$bias,
      bias_ci_lower_95 = p$bias_ci_lower,
      bias_ci_upper_95 = p$bias_ci_upper,
      mae = p$mae,
      mae_ci_lower_95 = p$mae_ci_lower,
      mae_ci_upper_95 = p$mae_ci_upper,
      delta_mae_vs_no_correction = delta[1],
      delta_mae_ci_lower_95 = delta[2],
      delta_mae_ci_upper_95 = delta[3],
      rmse = p$rmse,
      rmse_ci_lower_95 = p$rmse_ci_lower,
      rmse_ci_upper_95 = p$rmse_ci_upper,
      loa_lower = b$loa_lower,
      loa_upper = b$loa_upper
    )
    row_i <- row_i + 1L
  }
}
table2_core <- do.call(rbind, t2_core_rows)

threshold_path <- file.path(
  "outputs", "corrected_sodium_rounding_tail_sensitivity_20260801",
  "table_threshold_tail_metrics.csv"
)
threshold <- read.csv(threshold_path, check.names = FALSE)
metrics <- c("within_2", "within_2_5", "over_5", "over_8")
table2_threshold <- threshold[
  threshold$analysis_set %in% c("overall", "abs_delta_glucose_ge_100") &
    threshold$metric %in% metrics,
  c(
    "database", "analysis_set", "formula", "n", "bootstrap_unit",
    "n_bootstrap_units", "bootstrap_replicates", "metric", "estimate",
    "ci_lower_95", "ci_upper_95"
  )
]
stopifnot(
  nrow(table2_threshold) == 2L * 2L * 3L * length(metrics),
  all(table2_threshold$bootstrap_replicates == 2000L)
)

threshold_paired_path <- file.path(
  "outputs", "corrected_sodium_rounding_tail_sensitivity_20260801",
  "table_threshold_tail_paired_differences.csv"
)
threshold_paired <- read.csv(threshold_paired_path, check.names = FALSE)
table2_threshold_paired <- threshold_paired[
  threshold_paired$analysis_set %in% c(
    "overall", "abs_delta_glucose_ge_100"
  ) &
    threshold_paired$metric == "within_2_5" &
    threshold_paired$reference == "No correction" &
    threshold_paired$comparator %in% c("Katz 1.6", "Hillier 2.4"),
  c(
    "database", "analysis_set", "reference", "comparator", "n",
    "bootstrap_unit", "n_bootstrap_units", "bootstrap_replicates",
    "difference", "ci_lower_95", "ci_upper_95"
  )
]
stopifnot(
  nrow(table2_threshold_paired) == 8L,
  all(table2_threshold_paired$bootstrap_replicates == bootstrap_n)
)

paired_mae_path <- file.path(
  "outputs", "corrected_sodium_rounding_tail_sensitivity_20260801",
  "table_paired_mae_by_analysis_set.csv"
)
paired_mae <- read.csv(paired_mae_path, check.names = FALSE)
t2_high_change_rows <- list()
row_i <- 1L
for (database in names(cohorts)) {
  data <- cohorts[[database]]
  data <- data[abs(data$delta_glucose) >= 100, , drop = FALSE]
  for (formula in names(formula_columns)) {
    error <- abs(data[[formula_columns[[formula]]]] - data$followup_na)
    if (formula == "No correction") {
      delta <- c(NA_real_, NA_real_, NA_real_)
    } else {
      q <- paired_mae[
        paired_mae$database == database &
          paired_mae$analysis_set == "abs_delta_glucose_ge_100" &
          paired_mae$reference == "No correction" &
          paired_mae$comparator == formula,
        , drop = FALSE
      ]
      stopifnot(nrow(q) == 1L)
      delta <- c(q$mean_difference, q$ci_lower_95, q$ci_upper_95)
    }
    t2_high_change_rows[[row_i]] <- data.frame(
      database = database,
      formula = formula,
      n = nrow(data),
      mae = mean(error),
      delta_mae_vs_no_correction = delta[1],
      delta_mae_ci_lower_95 = delta[2],
      delta_mae_ci_upper_95 = delta[3]
    )
    row_i <- row_i + 1L
  }
}
table2_high_change <- do.call(rbind, t2_high_change_rows)
stopifnot(nrow(table2_high_change) == 6L)

assign_na_category <- function(x) {
  factor(
    ifelse(x < 135, "<135", ifelse(x <= 145, "135-145", ">145")),
    levels = c("<135", "135-145", ">145"), ordered = TRUE
  )
}

round_half_up <- function(x) {
  floor(x + 0.5)
}

weighted_kappa <- function(predicted_code, observed_code, power = 1) {
  k <- 3L
  tab <- table(
    factor(predicted_code, levels = seq_len(k)),
    factor(observed_code, levels = seq_len(k))
  )
  stopifnot(all(dim(tab) == c(k, k)))
  observed_p <- tab / sum(tab)
  expected_p <- outer(rowSums(tab), colSums(tab)) / sum(tab)^2
  distance <- abs(outer(seq_len(k), seq_len(k), "-")) / (k - 1)
  weights <- 1 - distance^power
  observed_agreement <- sum(weights * observed_p)
  expected_agreement <- sum(weights * expected_p)
  denominator <- 1 - expected_agreement
  if (abs(denominator) < .Machine$double.eps) return(NA_real_)
  (observed_agreement - expected_agreement) / denominator
}

bootstrap_indices <- function(data, database) {
  if (database == "MIMIC-IV") {
    return(replicate(
      bootstrap_n,
      sample.int(nrow(data), nrow(data), replace = TRUE),
      simplify = FALSE
    ))
  }
  cluster_rows <- split(seq_len(nrow(data)), data$hospitalid)
  replicate(bootstrap_n, {
    sampled <- sample.int(
      length(cluster_rows), length(cluster_rows), replace = TRUE
    )
    unlist(cluster_rows[sampled], use.names = FALSE)
  }, simplify = FALSE)
}

t3_summary_rows <- list()
t3_matrix_rows <- list()
summary_i <- 1L
matrix_i <- 1L
set.seed(seed)
for (database in names(cohorts)) {
  data <- cohorts[[database]]
  sets <- list(
    "Overall" = data,
    "Absolute glucose change >=100 mg/dL" = data[
      abs(data$delta_glucose) >= 100, , drop = FALSE
    ]
  )
  for (analysis_set in names(sets)) {
    subset <- sets[[analysis_set]]
    observed_code <- as.integer(assign_na_category(subset$followup_na))
    indices <- bootstrap_indices(subset, database)
    bootstrap_unit <- if (database == "MIMIC-IV") "patient" else "hospital"
    n_bootstrap_units <- if (database == "MIMIC-IV") {
      nrow(subset)
    } else {
      length(unique(subset$hospitalid))
    }

    for (rounding_rule in c(
      "Continuous prediction", "Prediction rounded to nearest integer"
    )) {
      predicted_code <- vapply(
        formula_columns,
        function(column) {
          predicted <- subset[[column]]
          if (rounding_rule == "Prediction rounded to nearest integer") {
            predicted <- round_half_up(predicted)
          }
          as.integer(assign_na_category(predicted))
        },
        integer(nrow(subset))
      )
      exact <- predicted_code == observed_code
      lower <- predicted_code < observed_code
      higher <- predicted_code > observed_code
      stopifnot(all(exact + lower + higher == 1L))

      point_kappa_linear <- vapply(
        seq_along(formula_columns),
        function(j) weighted_kappa(predicted_code[, j], observed_code, 1),
        numeric(1)
      )
      point_kappa_quadratic <- vapply(
        seq_along(formula_columns),
        function(j) weighted_kappa(predicted_code[, j], observed_code, 2),
        numeric(1)
      )
      names(point_kappa_linear) <- names(formula_columns)
      names(point_kappa_quadratic) <- names(formula_columns)

      exact_boot <- t(vapply(
        indices,
        function(index) colMeans(exact[index, , drop = FALSE]),
        numeric(length(formula_columns))
      ))
      kappa_boot <- t(vapply(
        indices,
        function(index) vapply(
          seq_along(formula_columns),
          function(j) weighted_kappa(
            predicted_code[index, j], observed_code[index], 1
          ),
          numeric(1)
        ),
        numeric(length(formula_columns))
      ))
      colnames(exact_boot) <- names(formula_columns)
      colnames(kappa_boot) <- names(formula_columns)

      for (formula in names(formula_columns)) {
        exact_ci <- quantile(
          exact_boot[, formula], c(0.025, 0.975),
          names = FALSE, na.rm = TRUE
        )
        kappa_ci <- quantile(
          kappa_boot[, formula], c(0.025, 0.975),
          names = FALSE, na.rm = TRUE
        )
        if (formula == "No correction") {
          exact_difference <- c(NA_real_, NA_real_, NA_real_)
        } else {
          point_difference <- mean(exact[, formula]) -
            mean(exact[, "No correction"])
          boot_difference <- exact_boot[, formula] -
            exact_boot[, "No correction"]
          difference_ci <- quantile(
            boot_difference, c(0.025, 0.975),
            names = FALSE, na.rm = TRUE
          )
          exact_difference <- c(
            point_difference, difference_ci[1], difference_ci[2]
          )
        }

        t3_summary_rows[[summary_i]] <- data.frame(
          database = database,
          analysis_set = analysis_set,
          rounding_rule = rounding_rule,
          formula = formula,
          n = nrow(subset),
          bootstrap_unit = bootstrap_unit,
          n_bootstrap_units = n_bootstrap_units,
          bootstrap_replicates = bootstrap_n,
          exact_n = sum(exact[, formula]),
          exact_pct = 100 * mean(exact[, formula]),
          exact_ci_lower_95 = 100 * exact_ci[1],
          exact_ci_upper_95 = 100 * exact_ci[2],
          exact_difference_vs_no_correction = exact_difference[1],
          exact_difference_ci_lower_95 = exact_difference[2],
          exact_difference_ci_upper_95 = exact_difference[3],
          predicted_lower_n = sum(lower[, formula]),
          predicted_lower_pct = 100 * mean(lower[, formula]),
          predicted_higher_n = sum(higher[, formula]),
          predicted_higher_pct = 100 * mean(higher[, formula]),
          weighted_kappa_linear = point_kappa_linear[formula],
          weighted_kappa_linear_ci_lower_95 = kappa_ci[1],
          weighted_kappa_linear_ci_upper_95 = kappa_ci[2],
          weighted_kappa_quadratic = point_kappa_quadratic[formula]
        )
        summary_i <- summary_i + 1L

        category_labels <- c("<135", "135-145", ">145")
        tab <- table(
          factor(
            predicted_code[, formula], levels = seq_len(3L),
            labels = category_labels
          ),
          factor(
            observed_code, levels = seq_len(3L), labels = category_labels
          )
        )
        for (predicted_category in rownames(tab)) {
          for (observed_category in colnames(tab)) {
            count <- unname(tab[predicted_category, observed_category])
            row_total <- sum(tab[predicted_category, ])
            t3_matrix_rows[[matrix_i]] <- data.frame(
              database = database,
              analysis_set = analysis_set,
              rounding_rule = rounding_rule,
              formula = formula,
              predicted_category = predicted_category,
              observed_category = observed_category,
              n = count,
              percent_of_analysis_set = 100 * count / nrow(subset),
              row_percent = ifelse(
                row_total > 0, 100 * count / row_total, NA_real_
              )
            )
            matrix_i <- matrix_i + 1L
          }
        }
      }
    }
  }
}
table3_summary <- do.call(rbind, t3_summary_rows)
table3_matrix <- do.call(rbind, t3_matrix_rows)
stopifnot(
  nrow(table3_summary) == 24L,
  nrow(table3_matrix) == 216L,
  all(abs(
    table3_summary$exact_pct + table3_summary$predicted_lower_pct +
      table3_summary$predicted_higher_pct - 100
  ) < 1e-8),
  all(table3_summary$weighted_kappa_linear >= -1 &
        table3_summary$weighted_kappa_linear <= 1),
  all(table3_summary$weighted_kappa_quadratic >= -1 &
        table3_summary$weighted_kappa_quadratic <= 1),
  all(is.finite(table3_summary$weighted_kappa_linear_ci_lower_95)),
  all(is.finite(table3_summary$weighted_kappa_linear_ci_upper_95))
)

write.csv(
  table1,
  file.path(out_dir, "table1_cohort_characteristics.csv"),
  row.names = FALSE, fileEncoding = "UTF-8"
)
write.csv(
  table2_core,
  file.path(out_dir, "table2_core_formula_performance.csv"),
  row.names = FALSE, fileEncoding = "UTF-8"
)
write.csv(
  table2_threshold,
  file.path(out_dir, "table2_threshold_performance.csv"),
  row.names = FALSE, fileEncoding = "UTF-8"
)
write.csv(
  table2_threshold_paired,
  file.path(out_dir, "table2_threshold_paired_differences.csv"),
  row.names = FALSE, fileEncoding = "UTF-8"
)
write.csv(
  table2_high_change,
  file.path(out_dir, "table2_high_change_mae.csv"),
  row.names = FALSE, fileEncoding = "UTF-8"
)
write.csv(
  table3_summary,
  file.path(out_dir, "table3_category_concordance_summary.csv"),
  row.names = FALSE, fileEncoding = "UTF-8"
)
write.csv(
  table3_matrix,
  file.path(out_dir, "table3_category_concordance_3x3.csv"),
  row.names = FALSE, fileEncoding = "UTF-8"
)

manifest <- data.frame(
  item = c(
    "random_seed", "mimic_n", "eicu_n", "mimic_high_change_n",
    "eicu_high_change_n", "bootstrap_replicates", "sodium_categories",
    "kappa_main", "category_analysis", "rounding_sensitivity"
  ),
  value = c(
    "2025", nrow(cohorts[["MIMIC-IV"]]), nrow(cohorts[["eICU-CRD"]]),
    sum(abs(cohorts[["MIMIC-IV"]]$delta_glucose) >= 100),
    sum(abs(cohorts[["eICU-CRD"]]$delta_glucose) >= 100),
    "2000", "<135 | 135-145 | >145", "linear weights",
    "post hoc exploratory",
    "predictions rounded half up to nearest integer"
  )
)
write.csv(
  manifest, file.path(out_dir, "analysis_manifest.csv"),
  row.names = FALSE, fileEncoding = "UTF-8"
)

cat("Table 1 rows:", nrow(table1), "\n")
cat("Table 2 core rows:", nrow(table2_core), "\n")
cat("Table 2 threshold rows:", nrow(table2_threshold), "\n")
cat("Table 2 threshold paired rows:", nrow(table2_threshold_paired), "\n")
cat("Table 2 high-change rows:", nrow(table2_high_change), "\n")
cat("Table 3 summary rows:", nrow(table3_summary), "\n")
cat("Table 3 matrix rows:", nrow(table3_matrix), "\n")
cat("Output:", normalizePath(out_dir), "\n")
