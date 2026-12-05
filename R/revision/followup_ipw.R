# A worker receives one database in a local pipe. All four workers use the same seed and resample the full eligible cohort.
invisible(Sys.setlocale("LC_COLLATE", "C"))
args <- commandArgs(TRUE)
out <- args[1]; db <- args[2]; spec <- args[3]
B <- 2000L
set.seed(2025)
ok <- function(test,where) if(!isTRUE(test)) stop(paste("IPW_CHECK",where),call.=FALSE)
d <- read.csv(file("stdin"), na.strings="NA",stringsAsFactors=FALSE)
s <- d$follow==1; f <- d$final==1
n <- nrow(d)
ok(n==if(db=="mimic") 4934L else 4164L,"baseline cohort")
ok(sum(f)==if(db=="mimic") 1539L else 643L,"evaluation cohort")
ok(all(!f|s) && all(d$db==db),"selection flags")
fixed <- cbind(intercept=1,male=d$male,vaso=d$vaso)
# Natural cubic spline of three df per fully observed covariate; positions fixed from the eligible cohort before resampling.
for(v in c("age","glucose","sodium","anchor_hours")){
  ok(!anyNA(d[[v]]),paste("missing fixed covariate",v))
  basis <- splines::ns(d[[v]],df=3)
  colnames(basis) <- paste0(v,seq_len(ncol(basis)))
  fixed <- cbind(fixed,basis)
}
continuous <- c("ph","bicarbonate","lactate","hr","map","rr","creatinine","bun")
analysis_vars <- c("age","male","glucose","sodium","anchor_hours",continuous,"vaso","score")
X <- fixed
for(v in c(continuous,if(spec=="score") "score")){
  obs <- d[[v]]
  raw <- if(v %in% c("lactate","creatinine","bun")) log1p(obs) else obs
  ok(sum(is.finite(raw))>=10 && sd(raw,na.rm=TRUE)>0,paste("no usable covariate",v))
  x <- (raw-mean(raw,na.rm=TRUE))/sd(raw,na.rm=TRUE)
  missing <- !is.finite(x); x[missing] <- 0
  X <- cbind(X,x); colnames(X)[ncol(X)] <- v
  if(any(missing)) {X <- cbind(X,as.numeric(missing));colnames(X)[ncol(X)] <- paste0(v,"_missing")}
}
# Intercept plus a missingness indicator makes the numerical fill a reparameterization of any constant fill.
q <- qr(X,tol=1e-9); if(q$rank<ncol(X)) X <- X[,sort(q$pivot[seq_len(q$rank)]),drop=FALSE]
storage.mode(X) <- "double"
y <- as.numeric(s)
cluster <- as.integer(factor(d$cluster,levels=sort(unique(d$cluster))))
hc <- max(cluster)
err <- as.matrix(d[,c("Uncorrected","Katz","Hillier")])
ok(all(is.finite(err[f,])),"missing formula error")
points <- function(mu) setNames(c(mu,mu[2]-mu[1],mu[3]-mu[1],mu[2]-mu[3]),
                  c("Uncorrected","Katz","Hillier","Katz-Uncorrected","Hillier-Uncorrected","Katz-Hillier"))
bounds <- function(w) unname(quantile(w,c(.01,.99),type=7))
cap <- function(x,b) pmax(b[1],pmin(b[2],x))
fit_ps <- function(freq,start=NULL) {
  mod <- suppressWarnings(glm.fit(x=X,y=y,weights=freq,start=start,family=binomial(),control=glm.control(epsilon=1e-8,maxit=60)))
  if(!isTRUE(mod$converged)) mod <- suppressWarnings(glm.fit(x=X,y=y,weights=freq,family=binomial(),control=glm.control(epsilon=1e-8,maxit=120)))
  ok(mod$converged && all(is.finite(mod$fitted.values)),"logistic convergence")
  mod
}
full <- fit_ps(rep.int(1,n))
initial <- ifelse(is.finite(full$coefficients),full$coefficients,0)
base_p <- mean(s); prob <- full$fitted.values
raw <- base_p/prob
cuts <- bounds(raw[s])
w <- cap(raw,cuts)
raw_no <- (1-base_p)/(1-prob)
wn <- cap(raw_no,bounds(raw_no[!s]))
performance <- function(weights, freq){
  wf <- weights[f]*freq[f]; ok(sum(wf)>0,"empty outcome set")
  points(colSums(err[f,,drop=FALSE]*wf)/sum(wf))
}
est <- performance(w,rep.int(1,n))
bs <- matrix(NA_real_,B,length(est))
families <- if(db=="mimic") "patient" else "hospital"
lowest_rank <- full$rank;max_iter <- full$iter
for(b in seq_len(B)) {
  if(db=="mimic"){
    drawn <- sample.int(n,n,replace=TRUE); freq<-tabulate(drawn,nbins=n)
  }else{
    hospitals <- tabulate(sample.int(hc,hc,replace=TRUE),nbins=hc)
    freq <- hospitals[cluster]; drawn<-rep.int(seq_len(n),freq)
  }
  m <- fit_ps(freq,initial)
  lowest_rank <- min(lowest_rank,m$rank);max_iter<-max(max_iter,m$iter)
  prob_s <- sum(freq*y)/sum(freq)
  wr <- prob_s/m$fitted.values
  lim <- bounds(wr[drawn[s[drawn]]])
  bs[b,] <- performance(cap(wr,lim),freq)
}
ok(all(is.finite(bs)) && max(abs(bs[,4]-bs[,5]-bs[,6]))<1e-10,"paired bootstrap identities")
ci <- t(apply(bs,2,quantile,probs=c(.025,.975),type=7,names=FALSE))
perf <- data.frame(estimand=names(est),estimate=as.numeric(est),lower=ci[,1],upper=ci[,2])
miss <- analysis_vars[vapply(analysis_vars,function(k) anyNA(d[[k]]),logical(1))]
vars <- setNames(lapply(analysis_vars,function(v) d[[v]]),analysis_vars)
for(v in miss) vars[[paste0(v,"_missing")]] <- as.integer(is.na(d[[v]]))
binary <- c("male","vaso",paste0(miss,"_missing"))
mean_w <- function(x,index,wt) {
  j <- index & is.finite(x)
  sum(x[j]*wt[j])/sum(wt[j])
}
one <- rep.int(1,n)
balance <- list()
for(design in c("final_vs_eligible","paired_vs_eligible","paired_vs_unpaired")){
 left <- if(design=="final_vs_eligible") f else s
 right <- if(design=="paired_vs_unpaired") !s else rep(TRUE,n)
 rw <- if(design=="paired_vs_unpaired") wn else one
 for(k in names(vars)){
  x <- vars[[k]]
  a <- mean_w(x,left,one); b <- mean_w(x,right,one)
  sa <- if(k %in% binary) a*(1-a) else var(x[left],na.rm=TRUE)
  sb <- if(k %in% binary) b*(1-b) else var(x[right],na.rm=TRUE)
  den <- sqrt((sa+sb)/2)
  if(!is.finite(den)||den==0) next
  aw <- mean_w(x,left,w); bw <- mean_w(x,right,rw)
  balance[[length(balance)+1L]] <- data.frame(design=design,variable=k,
    included=!(sub("_missing$","",k)=="score" && spec=="strict"),
    group_before=a,target_before=b,group_after=aw,target_after=bw,smd_before=(a-b)/den,smd_after=(aw-bw)/den)
 }
}
describe <- function(z) {
  p <- quantile(z,c(0,.01,.25,.5,.75,.99,1),names=FALSE)
  setNames(c(p,mean(z),sum(z)^2/sum(z^2)),c("min","p01","p25","median","p75","p99","max","mean","ess"))
}
wd <- list()
for(cohort in c("paired","final")){
 use <- if(cohort=="paired") s else f
 for(type in c("raw","truncated")){
   z <- if(type=="raw") raw[use] else w[use]
   wd[[length(wd)+1L]]<-data.frame(cohort=cohort,type=type,n=sum(use),as.list(describe(z)),check.names=FALSE)
 }
}
diagnostic <- data.frame(eligible=n,paired=sum(s),final=sum(f),resampling_units=hc,units_with_pairs=if(length(unique(cluster[s]))-length(unique(cluster[f]))<10L) paste0(length(unique(cluster[f])),"..",length(unique(cluster[f]))+9L) else as.character(length(unique(cluster[s]))),
   units_with_final=length(unique(cluster[f])),selection_rate=base_p,cut_low=cuts[1],cut_high=cuts[2],n_columns=ncol(X),
   rank_full=full$rank,min_boot_rank=lowest_rank,max_iterations=max_iter,valid_replicates=B,seed=2025,bootstrap_unit=families)
save <- function(x,file) {
 p <- file.path(out,file)
 ok(!file.exists(p),"output exists")
 write.csv(data.frame(database=db,model=spec,x,check.names=FALSE),p,row.names=FALSE)
}
save(perf,"performance.csv");save(do.call(rbind,balance),"balance.csv");save(do.call(rbind,wd),"weights.csv");save(diagnostic,"diagnostics.csv")
