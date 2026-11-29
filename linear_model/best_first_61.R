# Budgeted best-first selection and an independent all-input forest comparison.
# Run from the repository root after data_prep/rebuild_all.py.
# Usage: Rscript linear_model/best_first_61.R [rows_per_month] [budget]
if (dir.exists("data/r-library")) .libPaths(c(normalizePath("data/r-library"), .libPaths()))
library(data.table)
library(arrow)
library(ranger)
library(Matrix)
setDTthreads(2)
source("previous_work/analysis/delay_forest.R")
source("previous_work/analysis/study_inputs.R")
args = commandArgs(trailingOnly = TRUE)
rows_per_month = if (length(args) >= 1L) as.integer(args[1]) else 500L
budget = if (length(args) >= 2L) as.integer(args[2]) else 150L
if (is.na(rows_per_month) || rows_per_month < 100L || is.na(budget) || budget < 62L) {
  stop("Use at least 100 rows/month and a budget of at least 62 subsets.")
}
out = Sys.getenv("STUDY_OUTPUT_DIR", "linear_model/best_first_results")
model_dir = Sys.getenv("STUDY_61_DIR", "data/model_61")
smoke = identical(Sys.getenv("STUDY_SMOKE", "0"), "1")
dir.create(out, recursive = TRUE, showWarnings = FALSE)
inventory = fread("linear_model/candidate_variables.csv", colClasses = c(id = "character"))
candidates = inventory[role == "candidate"][order(as.integer(id))]
controls = inventory[role == "required control"]
stopifnot(nrow(candidates) == 61L, nrow(controls) == 2L)
paths = file.path(model_dir, "monthly", paste0(format(seq(as.Date("2023-01-01"),
                       as.Date("2025-12-01"), by = "month"), "%Y-%m"), ".parquet"))
if (!all(file.exists(paths))) stop("Rebuild the 36 feature partitions first; see data_prep/README.md.")
config_path = file.path(out,"run_config.rds")
config = list(rows_per_month=rows_per_month,budget=budget,smoke=smoke,
              files=data.frame(path=paths,size=file.info(paths)$size,mtime=as.numeric(file.info(paths)$mtime)),
              code=tools::md5sum(c("linear_model/best_first_61.R","linear_model/candidate_variables.csv",
                                   "previous_work/analysis/delay_forest.R")))
if (file.exists(config_path)) {
  if (!identical(readRDS(config_path),config)) stop("Data, code, or settings changed; use a new STUDY_OUTPUT_DIR.")
} else saveRDS(config,config_path)
set.seed(487)
sampled = lapply(paths, function(path) {
  d = as.data.table(read_parquet(path))
  d = d[!is.na(flight_id) & !is.na(scheduled_local_date) & is.finite(departure_delay_minutes)]
  setorder(d, flight_id)
  d[sample.int(.N, min(.N, rows_per_month))]
})
data = rbindlist(sampled, use.names = TRUE)
setnames(data, c(controls$variable, candidates$variable), c("control_hour", "control_week", paste0("v", 1:61)))
data[, flight_day := as.IDate(scheduled_local_date)]
data[, week_start := flight_day - (as.integer(flight_day)+3L) %% 7L]
stopifnot(!anyDuplicated(data$flight_id), !anyNA(data$control_hour), !anyNA(data$control_week))
weeks = unique(data[, .(week_start)])
weeks[, anchor := pmin(pmax(week_start+3L, as.IDate("2023-01-01")), as.IDate("2025-12-31"))]
weeks[, `:=`(year = format(anchor, "%Y"), quarter = (as.integer(format(anchor, "%m"))-1L) %/% 3L+1L)]
setorder(weeks, week_start)
set.seed(487)
weeks[, fold := sample(rep(sample.int(5L), length.out=.N)), by=.(year, quarter)]
data[, fold := weeks$fold[match(week_start, weeks$week_start)]]
stopifnot(!anyNA(data$fold), all(weeks[, uniqueN(fold), by=.(year,quarter)]$V1==5L))
fwrite(data[, .(flight_id, flight_day, week_start, fold)], file.path(out, "flight_folds.csv"))

# Every transform is learned from the fitting rows only. One categorical or
# cyclic variable may require multiple design columns, selected as a unit.
prepare_split = function(fit, calibration, validation) {
  n1 = nrow(fit); n2 = nrow(calibration); n3 = nrow(validation)
  all = rbindlist(list(copy(fit), copy(calibration), copy(validation)), use.names=TRUE)
  tr = seq_len(n1); cal = n1+seq_len(n2); val = n1+n2+seq_len(n3)
  hour = as.numeric(all$control_hour)/60
  week_angle = 2*pi*(as.numeric(all$control_week)-1)/(365.2425/7)
  control = cbind(intercept=1, hour=hour, week_sin=sin(week_angle), week_cos=cos(week_angle))
  blocks = vector("list", 61L)
  forest = data.table(ctrl_hour=hour, ctrl_week_sin=sin(week_angle), ctrl_week_cos=cos(week_angle))
  forest_cols = vector("list", 61L)
  for (i in 1:61) {
    name = paste0("v", i)
    kind = candidates$type[i]
    raw = all[[name]]
    if (grepl("categorical", kind, fixed=TRUE)) {
      value = as.character(raw)
      value[is.na(value) | value == ""] = "__MISSING__"
      counts = sort(table(value[tr]), decreasing=TRUE)
      keep = head(names(counts)[counts >= 25L], 50L)
      if (length(keep) == length(counts) && length(keep) > 1L) keep = head(keep, -1L)
      value[!value %in% keep] = "__OTHER__"
      levels = unique(c("__OTHER__", keep, "__UNUSED__"))
      f = factor(value, levels=levels)
      m = model.matrix(~ f)[, -1L, drop=FALSE]
      blocks[[i]] = m
      set(forest, j=name, value=f)
      forest_cols[[i]] = name
    } else {
      value = suppressWarnings(as.numeric(raw))
      missing = !is.finite(value)
      if (kind == "cyclic numeric") {
        radians = value*pi/180
        center = atan2(mean(sin(radians[tr]), na.rm=TRUE), mean(cos(radians[tr]), na.rm=TRUE))
        if (!is.finite(center)) center = 0
        radians[missing] = center
        m = cbind(sin(radians), cos(radians))
      } else {
        center = median(value[tr][is.finite(value[tr])])
        if (!is.finite(center)) center = 0
        value[missing] = center
        m = matrix(value, ncol=1L)
      }
      for (j in seq_len(ncol(m))) {
        center = mean(m[tr,j]); spread = sd(m[tr,j])
        if (!is.finite(spread) || spread == 0) spread = 1
        m[,j] = (m[,j]-center)/spread
      }
      blocks[[i]] = m
      cn = if (ncol(m)==1L) name else paste0(name, c("_sin", "_cos"))
      for (j in seq_along(cn)) set(forest, j=cn[j], value=m[,j])
      forest_cols[[i]] = cn
    }
  }
  forest[, departure_delay_minutes := all$departure_delay_minutes]
  list(control=control, blocks=blocks, forest=forest, forest_cols=forest_cols,
       train=tr, calibration=cal, validation=val, y=all$departure_delay_minutes)
}

auc = function(p, y) {
  event = y >= 15; n1 = sum(event); n0 = sum(!event)
  if (!n1 || !n0) return(NA_real_)
  (sum(rank(p, ties.method="average")[event])-n1*(n1+1)/2)/(n1*n0)
}
linear_predict = function(d, vars) {
  X = if (length(vars)) do.call(cbind, c(list(d$control), d$blocks[vars])) else d$control
  fit = lm.fit(X[d$train,,drop=FALSE], d$y[d$train])
  b = fit$coefficients; b[is.na(b)] = 0
  calibration = as.numeric(X[d$calibration,,drop=FALSE] %*% b)
  prediction = as.numeric(X[d$validation,,drop=FALSE] %*% b)
  residual = sort(d$y[d$calibration]-calibration)
  p = 1-findInterval(15-prediction,residual,left.open=TRUE)/length(residual)
  list(mean=prediction,p15=p,residual=residual)
}
evaluate = function(d, vars) {
  prediction = linear_predict(d, vars); y = d$y[d$validation]; event = y >= 15
  data.table(n=length(y), SSE=sum((prediction$mean-y)^2), SAE=sum(abs(prediction$mean-y)),
             brier_sum=sum((prediction$p15-event)^2), auc=auc(prediction$p15,y), pairs=sum(event)*sum(!event))
}
pooled_scores = function(rows) rows[, .(n=sum(n), RMSE=sqrt(sum(SSE)/sum(n)), MAE=sum(SAE)/sum(n),
                                          Brier=sum(brier_sum)/sum(n), AUC=weighted.mean(auc,pairs,na.rm=TRUE))]

# Evaluate all single variables first; then expand the best evaluated subset,
# trying remaining variables in their single-variable AUC order. Each candidate
# is evaluated once per outer fold. The budget is fixed before model assessment.
search = function(splits, outer) {
  cache = new.env(hash=TRUE, parent=emptyenv())
  nodes = list(); count = 0L
  key = function(v) if (!length(v)) "empty" else paste(sort(v),collapse="-")
  visit = function(v) {
    v=sort(unique(v)); k=key(v)
    if (exists(k,envir=cache,inherits=FALSE) || count >= budget) return(invisible(NULL))
    result = pooled_scores(rbindlist(lapply(splits, function(d) evaluate(d,v))))
    count <<- count+1L
    entry = list(key=k, vars=v, AUC=result$AUC, result=result, expanded=FALSE)
    assign(k,entry,envir=cache); nodes[[length(nodes)+1L]] <<- k
    invisible(NULL)
  }
  visit(integer())
  for (v in 1:61) visit(v)
  singles = vapply(1:61, function(v) get(key(v),envir=cache)$AUC, numeric(1))
  order_vars = order(-singles, 1:61, na.last=TRUE)
  while (count < budget) {
    candidates = lapply(nodes,function(k) get(k,envir=cache))
    available = which(!vapply(candidates, `[[`, logical(1), "expanded"))
    if (!length(available)) break
    priorities = vapply(candidates[available], `[[`, numeric(1), "AUC")
    sizes = lengths(lapply(candidates[available], `[[`, "vars"))
    idx = available[order(-priorities,sizes,na.last=TRUE)[1]]
    node = candidates[[idx]]; node$expanded=TRUE; assign(node$key,node,envir=cache)
    for (v in setdiff(order_vars,node$vars)) {
      visit(c(node$vars,v))
      if (count >= budget) break
    }
  }
  entries = lapply(nodes,function(k) get(k,envir=cache))
  ranking = order(-vapply(entries, `[[`, numeric(1), "AUC"),
                  lengths(lapply(entries, `[[`, "vars")),na.last=TRUE)
  trace = rbindlist(lapply(seq_along(entries),function(i) {
    x=entries[[i]]
    cbind(data.table(outer_fold=outer, order=i, subset=x$key, n_variables=length(x$vars)), x$result)
  }))
  list(vars=entries[[ranking[1]]]$vars, trace=trace, evaluated=count)
}

forest_fit = function(d, leaf, seed, trees) {
  train = d$forest[d$train]
  predictors = setdiff(names(train),"departure_delay_minutes")
  fit_delay_forest(reformulate(predictors,response="departure_delay_minutes"), train, leaf, seed, trees)
}
forest_prob = function(model, newdata) {
  batches = split(seq_len(nrow(newdata)),(seq_len(nrow(newdata))-1L)%/%512L)
  unlist(lapply(batches,function(ids) {
    m = forest_mass(model,newdata[ids])
    as.numeric(Matrix::colSums(m[model$support >= 15,,drop=FALSE]))
  }),use.names=FALSE)
}

selected = list(); traces = list(); outer_scores = list(); importance = list(); tuning = list()
for (outer in if (smoke) 1L else 1:5) {
  checkpoint=file.path(out,paste0("checkpoint_fold_",outer,".rds"))
  if (file.exists(checkpoint)) {
    saved=readRDS(checkpoint)
    traces[[outer]]=saved$trace; selected[[outer]]=saved$selected; tuning[[outer]]=saved$tuning
    outer_scores[[outer]]=saved$scores; importance[[outer]]=saved$importance
    message("Outer fold ",outer,": restored completed checkpoint")
    next
  }
  message("Outer fold ",outer,": preparing training-only transforms")
  splits = lapply(setdiff(1:5,outer),function(inner) {
    available=setdiff(1:5,c(outer,inner)); cal=available[1]
    prepare_split(data[fold %in% setdiff(available,cal)], data[fold==cal], data[fold==inner])
  })
  message("Outer fold ",outer,": budgeted best-first search")
  result=search(splits,outer)
  traces[[outer]]=result$trace
  selected[[outer]]=if (length(result$vars)) data.table(outer_fold=outer, variable_id=result$vars,
                                variable=candidates$variable[result$vars]) else
    data.table(outer_fold=outer, variable_id=NA_integer_, variable="(controls only)")
  message("Outer fold ",outer,": tuning all-input forest")
  tune=rbindlist(lapply(c(25L,100L),function(leaf) {
    scores=rbindlist(lapply(seq_along(splits),function(i) {
      d=splits[[i]]
      model=forest_fit(d,leaf,487L+outer*10L+i,32L)
      p=forest_prob(model,d$forest[d$validation]); y=d$y[d$validation]
      data.table(auc=auc(p,y),pairs=sum(y>=15)*sum(y<15))
    }))
    data.table(outer_fold=outer,leaf=leaf,AUC=weighted.mean(scores$auc,scores$pairs,na.rm=TRUE))
  }))
  tuning[[outer]]=tune
  leaf=tune[order(-AUC,leaf)]$leaf[1]
  remain=setdiff(1:5,outer); cal=remain[1]
  d=prepare_split(data[fold %in% setdiff(remain,cal)],data[fold==cal],data[fold==outer])
  y=d$y[d$validation]; event=y>=15
  lin=linear_predict(d,result$vars)
  lin_crps=distribution_scores(y,lin$mean,lin$residual)[["CRPS"]]
  model=forest_fit(d,leaf,2487L+outer,64L)
  hold=d$forest[d$validation]
  f=score_delay_forest(model,hold)
  outer_scores[[outer]]=rbind(
    data.table(outer_fold=outer,model="best_first_linear",n=length(y),SSE=sum((lin$mean-y)^2),
               SAE=sum(abs(lin$mean-y)),brier_sum=sum((lin$p15-event)^2),auc=auc(lin$p15,y),
               pairs=sum(event)*sum(!event),crps_sum=lin_crps*length(y),leaf=NA_integer_),
    data.table(outer_fold=outer,model="all_input_forest",n=length(y),SSE=sum((f$mean-y)^2),
               SAE=sum(abs(f$mean-y)),brier_sum=sum((f$p15-event)^2),auc=auc(f$p15,y),
               pairs=sum(event)*sum(!event),crps_sum=sum(f$crps),leaf=leaf))
  # Descriptive permutation importance on held-out rows. It is not used to
  # select variables, tune the model, or assess a new refitted model.
  base_auc=auc(f$p15,y)
  importance[[outer]]=rbindlist(lapply(1:61,function(v) {
    altered=copy(hold); set.seed(30000L+outer*100L+v); order=sample.int(nrow(hold))
    for (column in d$forest_cols[[v]]) set(altered,j=column,value=hold[[column]][order])
    p=forest_prob(model,altered)
    data.table(outer_fold=outer,variable_id=v,variable=candidates$variable[v],
               auc_drop=base_auc-auc(p,y),brier_increase=mean((p-event)^2)-mean((f$p15-event)^2))
  }))
  fwrite(rbindlist(traces),file.path(out,"search_trace.csv"))
  fwrite(rbindlist(selected),file.path(out,"selected_by_fold.csv"))
  fwrite(rbindlist(tuning),file.path(out,"forest_tuning.csv"))
  fwrite(rbindlist(outer_scores),file.path(out,"outer_scores.csv"))
  fwrite(rbindlist(importance),file.path(out,"forest_permutation_importance.csv"))
  saveRDS(list(trace=traces[[outer]],selected=selected[[outer]],tuning=tuning[[outer]],
               scores=outer_scores[[outer]],importance=importance[[outer]]),checkpoint)
  message("Outer fold ",outer," complete; searched ",result$evaluated," subsets")
}
oof=rbindlist(outer_scores)
summary=oof[, .(n=sum(n),RMSE=sqrt(sum(SSE)/sum(n)),MAE=sum(SAE)/sum(n),
                 Brier=sum(brier_sum)/sum(n),AUC=weighted.mean(auc,pairs,na.rm=TRUE),
                 CRPS=sum(crps_sum)/sum(n)),by=model]
fwrite(summary,file.path(out,"performance.csv"))
freq=rbindlist(selected)[!is.na(variable_id), .(folds_selected=uniqueN(outer_fold)),by=.(variable_id,variable)][order(-folds_selected,variable_id)]
fwrite(freq,file.path(out,"selection_frequency.csv"))
imp=rbindlist(importance)[, .(mean_auc_drop=mean(auc_drop),mean_brier_increase=mean(brier_increase)),
                          by=.(variable_id,variable)][order(-mean_auc_drop)]
fwrite(imp,file.path(out,"importance_summary.csv"))
writeLines(capture.output(sessionInfo()),file.path(out,"r_session.txt"))
print(summary)
