# Verify the projected five-variable loader reproduces the earlier full-data
# training-only transformations for controls and the selected variables.
lines=readLines("nonlinear_model/compare_selected_61.R",warn=FALSE)
end=grep("^result_dir =",lines)
stopifnot(length(end)==1L)
eval(parse(text=lines[seq_len(end-1L)]),envir=.GlobalEnv)
original=new.env(parent=.GlobalEnv)
original$candidates=inventory[role=="candidate"][order(as.integer(id))]
expr=parse("linear_model/best_first_61.R")
matches=which(vapply(expr,function(x) is.call(x) && length(x)>=3L &&
  as.character(x[[1]]) %in% c("=","<-") && identical(as.character(x[[2]]),"prepare_split"),logical(1)))
stopifnot(length(matches)==1L)
eval(expr[[matches]],envir=original)
full=copy(data)
for (i in setdiff(1:61,c(18,21,22))) set(full,j=paste0("v",i),value=NA)
for (outer in 1:5) {
  remaining=setdiff(1:5,outer); cal=remaining[1]
  a=prepare_split(data[fold %in% setdiff(remaining,cal)],data[fold==cal],data[fold==outer])
  b=original$prepare_split(full[fold %in% setdiff(remaining,cal)],full[fold==cal],full[fold==outer])
  for (name in c("ctrl_hour","ctrl_week_sin","ctrl_week_cos","v18","v21","v22","departure_delay_minutes")) {
    stopifnot(isTRUE(all.equal(a$forest[[name]],b$forest[[name]],tolerance=1e-12,check.attributes=FALSE)))
  }
}
cat("Verified selected inputs and controls match original preprocessing in all five outer splits.\n")
