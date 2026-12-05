# Input is an anonymous local pipe containing only the final MIMIC errors and two exposure variables.
invisible(Sys.setlocale("LC_COLLATE", "C"))
args <- commandArgs(TRUE)
d <- read.csv(file("stdin"),stringsAsFactors=FALSE)
stopifnot(nrow(d)==1539, all(is.finite(as.matrix(d[,c("Uncorrected","Katz","Hillier")]))))
old <- read.csv(file.path(args[2], "paired_strata.csv"))
errors <- as.matrix(d[,c("Uncorrected","Katz","Hillier")])
names_out <- c("Katz-Uncorrected","Hillier-Uncorrected","Katz-Hillier")
g <- list(insulin_documented=d$given==1,insulin_no_record=d$given==0,
          fluid_no_record=d$fluid==0,fluid_0_to_999=d$fluid>0 & d$fluid<1000,fluid_1000_plus=d$fluid>=1000)
result <- list()
for (k in names(g)) {
  x <- errors[g[[k]],,drop=FALSE]
  diffs <- cbind(x[,2]-x[,1],x[,3]-x[,1],x[,2]-x[,3])
  n <- nrow(x)
  stopifnot(n>=10L)
  set.seed(2025)
  bs <- replicate(2000L,colMeans(diffs[sample.int(n,n,replace=TRUE),,drop=FALSE]))
  ci <- t(apply(bs,1,quantile,probs=c(.025,.975),names=FALSE))
  z <- data.frame(database="mimic",level=k,n=n,contrast=names_out,
                  estimate=colMeans(diffs),lower=ci[,1],upper=ci[,2],source="new patient bootstrap")
  if(startsWith(k,"fluid_")){
    ref <- old[old$database=="mimic" & old$dimension=="fluid" & old$level==sub("^fluid_","",k),]
    stopifnot(nrow(ref)==1,as.integer(ref$n)==n,
              max(abs(unlist(z[3,c("estimate","lower","upper")])-unlist(ref[c("estimate","lower","upper")]))) < .000051)
    z[3,c("estimate","lower","upper")] <- ref[c("estimate","lower","upper")]
    z$source[3] <- "paired_strata.csv (verified)"
  }
  result[[k]] <- z
}
dest <- file.path(args[1],"treatment_contrasts.csv")
stopifnot(!file.exists(dest))
write.csv(do.call(rbind,result),dest,row.names=FALSE)
