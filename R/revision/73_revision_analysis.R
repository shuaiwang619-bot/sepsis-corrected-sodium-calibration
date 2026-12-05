# Called by python/revision/run_revision.py from the R/revision directory.
invisible(Sys.setlocale("LC_COLLATE", "C"))
bootstrap_n <- 2000L
seed <- 2025L
set.seed(seed)
check <- function(test, label) if (!isTRUE(test)) stop(paste("REVISION_CHECK", label), call. = FALSE)
args <- commandArgs(trailingOnly = TRUE)
out <- args[1]
outputs <- args[2]
scripts <- "."
source(file.path(scripts, "59_mimic_v3.R"), encoding = "UTF-8")
source(file.path(scripts, "60_eicu_v3.R"), encoding = "UTF-8")
dall <- read.csv(file("stdin"), na.strings = c("NA", ""), stringsAsFactors = FALSE)
flag <- function(x) {
  s <- tolower(as.character(x))
  check(all(is.na(s) | s %in% c("t","true","1","f","false","0")), "boolean encoding")
  ifelse(is.na(s), NA, s %in% c("t","true","1"))
}
flags <- c("utest","dm","ketone_result","ket","acid","hyperosm","dka_v3","hhs_v3",
           "strict_exclude","possible_dka","broad_exclude","given","drip","strong_sodium_or_osmotic_therapy")
for (s in flags) dall[[s]] <- flag(dall[[s]])
same_flag <- function(a, b) all(is.na(a) == is.na(b)) && all(a[!is.na(a)] == b[!is.na(b)])
validate_v3 <- function(d) {
  blood <- d$bhb >= 3
  urine <- d$utest
  ket <- ifelse(is.na(blood), urine, ifelse(is.na(urine) | blood == urine, blood, NA))
  acid <- d$baseline_ph < 7.30 | d$baseline_bicarbonate < 18
  effective <- 2 * d$baseline_na + d$baseline_glucose / 18
  hyper <- effective > 300 | effective + d$bun / 2.8 > 320
  dka <- (d$baseline_glucose >= 200 | d$dm) & ket & acid
  hhs <- d$baseline_glucose >= 600 & hyper & !ket & d$baseline_ph >= 7.30 & d$baseline_bicarbonate >= 15
  strict <- dka %in% TRUE | hhs %in% TRUE
  possible <- d$baseline_glucose >= 200 & acid %in% TRUE & !d$ketone_result
  check(same_flag(ket, d$ket) && same_flag(acid, d$acid) && same_flag(hyper, d$hyperosm), "v3 component rules")
  check(same_flag(dka, d$dka_v3) && same_flag(hhs, d$hhs_v3), "v3 DKA and HHS three-valued rules")
  check(!anyNA(d$ketone_result) && all(d$ketone_result[!is.na(ket)]) && !any(strict & possible), "documented ketone results")
  check(same_flag(strict,d$strict_exclude) && same_flag(possible,d$possible_dka) &&
          same_flag(strict | possible,d$broad_exclude), "nested exclusion rules")
  move <- d$followup_glucose - d$baseline_glucose
  check(all(d$glucose_direction == ifelse(move == 0,"unchanged",ifelse(move > 0,"increase","decrease"))), "glucose direction")
  check(all(d$baseline_glucose >= 180) && all(d$baseline_glucose_stratum == ifelse(d$baseline_glucose<300,
       "180-299",ifelse(d$baseline_glucose<400,"300-399",">=400"))), "baseline glucose strata")
  check(max(abs(d$baseline_na - 1.6*move/100 - d$predicted_followup_na_katz)) < 1e-8 &&
        max(abs(d$baseline_na - 2.4*move/100 - d$predicted_followup_na_hillier)) < 1e-8, "frozen formula values")
}
method <- c("Uncorrected","Katz","Hillier")
errors <- function(d) cbind(Uncorrected=d$baseline_na-d$followup_na, Katz=d$predicted_followup_na_katz-d$followup_na,
                           Hillier=d$predicted_followup_na_hillier-d$followup_na)
stat <- function(x) {
  m <- colMeans(x)
  mae <- colMeans(abs(x))
  spread <- 1.96*apply(x,2,sd)
  rbind(bias=m, mae=mae, rmse=sqrt(colMeans(x^2)), within2_pct=100*colMeans(abs(x)<=2),
        loa_low=m-spread, loa_high=m+spread, delta_vs_uncorrected=mae-mae[1])
}
limits <- function(x) as.numeric(quantile(x,c(.025,.975),names=FALSE,type=7))
index_sampler <- function(d, db) {
  n <- nrow(d)
  if (db == "mimic") return(function() sample.int(n,n,replace=TRUE))
  groups <- split(seq_len(n), d$cluster)
  h <- length(groups)
  function() unlist(groups[sample.int(h,h,replace=TRUE)], use.names=FALSE)
}
paired <- function(d, db, reset=TRUE, contrasts=cbind(2L,1L)) {
  if (reset) set.seed(seed)
  x <- abs(errors(d))
  idx <- index_sampler(d,db)
  t(vapply(seq_len(nrow(contrasts)), function(i) {
    delta <- x[,contrasts[i,1]] - x[,contrasts[i,2]]
    v <- replicate(bootstrap_n,mean(delta[idx()]))
    c(estimate=mean(delta),lower=limits(v)[1],upper=limits(v)[2])
  }, numeric(3)))
}
metrics <- list()
crisis_pair <- list()
strata <- list()
overall <- list()
exposures <- list()
ascertain <- list()
for (db in c("mimic","eicu")) {
  d <- dall[dall$database==db,,drop=FALSE]
  if (db=="mimic") check_mimic(d) else check_eicu(d)
  n <- nrow(d)
  folder <- if(db=="mimic") "mimic_corrected_sodium_calibration_final_20260730" else "eicu_corrected_sodium_calibration_20260730"
  original <- file.path(outputs,folder)
  unit <- if(db=="mimic") "patient" else "hospital"
  frozen <- read.csv(file.path(original,"table_paired_formula_comparison.csv"))
  check(all(frozen$contrast == c("Katz 1.6 MAE minus No correction MAE","Hillier 2.4 MAE minus No correction MAE",
                                 "Hillier 2.4 MAE minus Katz 1.6 MAE")), "original comparison order")
  all_pairs <- paired(d,db,contrasts=rbind(c(2,1),c(3,1),c(2,3)))
  signed <- as.matrix(frozen[,c("mean_difference","ci_lower_95","ci_upper_95")])
  signed[3,] <- -signed[3,c(1,3,2)]
  check(max(abs(signed - all_pairs)) < 1e-8, paste(db,"frozen overall paired estimates and interval endpoints"))
  overall[[db]] <- data.frame(database=db,n=n,contrast=c("Katz-Uncorrected","Hillier-Uncorrected","Katz-Hillier"),
                              estimate=all_pairs[,1],lower=all_pairs[,2],upper=all_pairs[,3],unit=unit,B=bootstrap_n,seed=seed)
  initial <- read.csv(file.path(original,"table_primary_formula_metrics.csv"))
  bland <- read.csv(file.path(original,"table_bland_altman_proportional_bias.csv"))
  check(identical(initial$formula,bland$formula), "original formula order")
  cohorts <- list(main=rep(TRUE,n),strict=!d$strict_exclude,broad=!d$broad_exclude)
  for (scenario in names(cohorts)) {
    dd <- d[cohorts[[scenario]],,drop=FALSE]
    N <- nrow(dd)
    n_show <- N
    x <- errors(dd)
    point <- stat(x)
    idx <- index_sampler(dd,db)
    set.seed(seed)
    boots <- replicate(bootstrap_n, stat(x[idx(),,drop=FALSE]), simplify="array")
    lo <- apply(boots,c(1,2),function(v) limits(v)[1])
    hi <- apply(boots,c(1,2),function(v) limits(v)[2])
    full_set <- all(cohorts[[scenario]])
    if(full_set) {
      for(nm in c("bias","mae","rmse","within2_pct")) {
        field <- if(nm=="within2_pct") "within_2" else nm
        scale <- if(nm=="within2_pct") 100 else 1
        check(max(abs(point[nm,]-initial[[field]]*scale)) < 1e-8, paste(db,"main metrics"))
        lo[nm,] <- initial[[paste0(field,"_ci_lower")]]*scale
        hi[nm,] <- initial[[paste0(field,"_ci_upper")]]*scale
      }
      for(nm in c("loa_low","loa_high")) {
        field <- if(nm=="loa_low") "loa_lower" else "loa_upper"
        check(max(abs(point[nm,]-bland[[field]])) < 1e-8, paste(db,"main limits of agreement"))
        lo[nm,] <- bland[[paste0(field,"_ci_lower_95")]]
        hi[nm,] <- bland[[paste0(field,"_ci_upper_95")]]
      }
      lo["delta_vs_uncorrected",2:3] <- all_pairs[1:2,2]
      hi["delta_vs_uncorrected",2:3] <- all_pairs[1:2,3]
    }
    k <- paste(db,scenario)
    rows <- data.frame(database=db,scenario=scenario,n=n_show,formula=method)
    for(nm in rownames(point)) {
      rows[[nm]] <- as.numeric(point[nm,])
      rows[[paste0(nm,"_lo")]] <- as.numeric(lo[nm,])
      rows[[paste0(nm,"_hi")]] <- as.numeric(hi[nm,])
    }
    metrics[[k]] <- rows
    pp <- if(full_set) all_pairs[3,] else paired(dd,db,contrasts=cbind(2L,3L))[1,]
    crisis_pair[[k]] <- data.frame(database=db,scenario=scenario,n=n_show,estimate=pp[1],lower=pp[2],upper=pp[3])
  }
  ascertain[[db]] <- data.frame(database=db,n=n,graded_ketones=sum(!is.na(d$ket)),
                    dka_confirmed=sum(d$dka_v3 %in% TRUE),hhs_confirmed=sum(d$hhs_v3 %in% TRUE),
                    strict_excluded=sum(d$strict_exclude),broad_excluded=sum(d$broad_exclude))
  fluid <- ifelse(d$isotonic_ml==0,"no_record",ifelse(d$isotonic_ml<1000,"0_to_999","1000_plus"))
  groups <- list(direction=list(decrease=d$glucose_direction=="decrease",increase=d$glucose_direction=="increase",
                                unchanged=d$glucose_direction=="unchanged"),
                 baseline=setNames(lapply(c("180-299","300-399",">=400"),function(x) d$baseline_glucose_stratum==x),
                                   c("180-299","300-399",">=400")))
  if(db=="mimic") {
    fluids <- setNames(lapply(c("no_record","0_to_999","1000_plus"),function(x) fluid==x),c("no_record","0_to_999","1000_plus"))
    groups$fluid <- fluids
    groups$strong <- list(excluded=!d$strong_sodium_or_osmotic_therapy)
  }
  for (dimension in names(groups)) {
    g <- groups[[dimension]]
    ns <- vapply(g,sum,integer(1))
    labels <- ns
    if(dimension!="strong") check(sum(ns)==n, "complete strata")
    for (i in seq_along(g)) {
      dd <- d[g[[i]],,drop=FALSE]
      pp <- if(ns[i]<10) rep(NA_real_,3) else paired(dd,db,contrasts=cbind(2L,3L))[1,]
      identity <- names(g)[i]=="unchanged"
      if(identity) {
        check(all(abs(errors(dd)[,2]-errors(dd)[,3]) < 1e-10), "unchanged glucose identity")
        pp <- c(0,0,0)  # Algebraic for any sample with unchanged glucose; independent of small-cell size.
      }
      strata[[length(strata)+1L]] <- data.frame(database=db,dimension=dimension,level=names(g)[i],n=labels[i],
                                                estimate=pp[1],lower=pp[2],upper=pp[3],basis=if(identity) "formula identity" else "bootstrap",unit=unit,B=bootstrap_n,seed=seed)
    }
  }
  if (db=="mimic") {
    treatment <- list(documented=d$given,no_record=!d$given)
    both <- list()
    for(t in names(treatment)) for(f in names(fluids)) both[[paste(t,f,sep="/")]] <- treatment[[t]] & fluids[[f]]
    for (dimension in c("insulin","fluid","insulin_fluid")) {
      groups_therapy <- switch(dimension,insulin=treatment,fluid=fluids,insulin_fluid=both)
      ns <- vapply(groups_therapy,sum,integer(1))
      check(sum(ns)==n,"complete exposure groups")
      shown <- ns
      for(i in seq_along(groups_therapy)) {
        xx <- errors(d[groups_therapy[[i]],,drop=FALSE])
        m <- if(ns[i]>=10) stat(xx) else matrix(NA_real_,nrow=7,ncol=3,dimnames=list(rownames(stat(errors(d))),method))
        exposures[[length(exposures)+1L]] <- data.frame(database=db,dimension=dimension,level=names(groups_therapy)[i],
            n=shown[i],formula=method,bias=m["bias",],mae=m["mae",],rmse=m["rmse",],within2_pct=m["within2_pct",],
            loa_low=m["loa_low",],loa_high=m["loa_high",])
      }
    }
  } else {
    hs <- length(unique(d$cluster))
    on <- sum(d$drip)
    h_on <- length(unique(d$cluster[d$drip]))
    coverage <- data.frame(unit=c("patients","hospitals"),denominator=c(n,hs),with_record=c(on,h_on),
                           pct=100*c(on/n,h_on/hs))
  }
}
write_agg <- function(data,name) {
  dest <- file.path(out,name)
  check(!file.exists(dest),"output path must be new")
  nums <- vapply(data,is.double,logical(1))
  for(nm in names(data)[nums]) data[[nm]] <- round(data[[nm]],if(grepl("pct",nm)) 1 else 4)
  write.csv(data,dest,row.names=FALSE,na="",fileEncoding="UTF-8")
}
write_agg(do.call(rbind,metrics),"crisis_formula_metrics.csv")
write_agg(do.call(rbind,crisis_pair),"crisis_paired.csv")
write_agg(do.call(rbind,strata),"paired_strata.csv")
write_agg(do.call(rbind,overall),"table2_paired.csv")
write_agg(do.call(rbind,exposures),"mimic_treatment.csv")
write_agg(coverage,"eicu_infusion_coverage.csv")
write_agg(do.call(rbind,ascertain),"crisis_ascertainment.csv")
