# Course-taught nonlinear models on the three-variable best-first subset.
# Run from repository root after linear_model/best_first_61.R.
if (dir.exists("data/r-library")) .libPaths(c(normalizePath("data/r-library"), .libPaths()))
library(data.table)
library(arrow)
library(ranger)
library(Matrix)
library(rpart)
library(splines)
library(gbm)
library(FNN)
setDTthreads(2)
source("previous_work/analysis/delay_forest.R")
source("previous_work/analysis/study_inputs.R")
inventory=fread("linear_model/candidate_variables.csv",colClasses=c(id="character"))
benchmark_dir=Sys.getenv("STUDY_BEST_FIRST_DIR", "linear_model/best_first_results")
requested_models=Sys.getenv("STUDY_MODELS", "")
fields=inventory[id %in% c("C1","C2","18","21","22"), .(id,variable)]
ids=c("C1","C2","18","21","22")
fields=fields[match(ids,id)]
manifest=fread(file.path(benchmark_dir,"flight_folds.csv"))
months=format(seq(as.Date("2023-01-01"),as.Date("2025-12-01"),by="month"),"%Y-%m")
data=rbindlist(lapply(months,function(m) {
  file=file.path("data/model_61/monthly",paste0(m,".parquet"))
  wanted=manifest[substr(flight_id,1,7)==m,flight_id]
  x=as.data.table(read_parquet(file,col_select=tidyselect::all_of(c("flight_id","departure_delay_minutes",fields$variable))))
  x[flight_id %in% wanted]
}))
setnames(data,fields$variable,c("control_hour","control_week","v18","v21","v22"))
data=merge(manifest[,.(flight_id,fold)],data,by="flight_id",all.x=TRUE,sort=FALSE)
stopifnot(nrow(data)==nrow(manifest),!anyDuplicated(data$flight_id),!anyNA(data$departure_delay_minutes))
prepare_split=function(fit,calibration,validation) {
  n1=nrow(fit); n2=nrow(calibration); n3=nrow(validation)
  all=rbindlist(list(copy(fit),copy(calibration),copy(validation)),use.names=TRUE)
  tr=seq_len(n1); cal=n1+seq_len(n2); val=n1+n2+seq_len(n3)
  hour=as.numeric(all$control_hour)/60
  angle=2*pi*(as.numeric(all$control_week)-1)/(365.2425/7)
  forest=data.table(ctrl_hour=hour,ctrl_week_sin=sin(angle),ctrl_week_cos=cos(angle))
  for (name in c("v18","v21","v22")) {
    value=suppressWarnings(as.numeric(all[[name]]))
    center=median(value[tr][is.finite(value[tr])])
    if (!is.finite(center)) center=0
    value[!is.finite(value)]=center
    center=mean(value[tr]); spread=sd(value[tr]); if (!is.finite(spread) || spread==0) spread=1
    set(forest,j=name,value=(value-center)/spread)
  }
  forest[,departure_delay_minutes:=all$departure_delay_minutes]
  list(forest=forest,train=tr,calibration=cal,validation=val,y=all$departure_delay_minutes)
}
auc=function(p,y) {
  event=y>=15; n1=sum(event); n0=sum(!event)
  if (!n1 || !n0) return(NA_real_)
  (sum(rank(p,ties.method="average")[event])-n1*(n1+1)/2)/(n1*n0)
}
result_dir = Sys.getenv("STUDY_COMPARISON_DIR", "nonlinear_model/selected_input_results")
dir.create(result_dir, recursive=TRUE, showWarnings=FALSE)
comparison_config=function() {
  paths=file.path("data/model_61/monthly",paste0(months,".parquet"))
  references=c("nonlinear_model/compare_selected_61.R","linear_model/candidate_variables.csv",
               file.path(benchmark_dir,"flight_folds.csv"),file.path(benchmark_dir,"selected_by_fold.csv"),
               file.path(benchmark_dir,"held_out_predictions.csv"),file.path(benchmark_dir,"performance.csv"),
               "previous_work/analysis/delay_forest.R","previous_work/analysis/study_inputs.R")
  list(files=data.frame(path=paths,size=file.info(paths)$size,mtime=as.numeric(file.info(paths)$mtime)),
       hashes=tools::md5sum(references),models=requested_models,packages=vapply(c("ranger","gbm","FNN","data.table","arrow"),
                                    function(p) as.character(packageVersion(p)),character(1)))
}
config_path=file.path(result_dir,"run_config.rds")
config=comparison_config()
if (file.exists(config_path)) {
  if (!identical(readRDS(config_path),config)) stop("Inputs, code or packages changed; choose a new STUDY_COMPARISON_DIR.")
} else if (file.exists(file.path(result_dir,"outer_scores.csv"))) {
  stop("Existing scores have no run configuration; use a new STUDY_COMPARISON_DIR.")
} else saveRDS(config,config_path)
chosen = fread(file.path(benchmark_dir,"selected_by_fold.csv"))
for (f in 1:5) stopifnot(setequal(chosen[outer_fold==f, variable_id],c(18L,21L,22L)))
original = fread(file.path(benchmark_dir,"held_out_predictions.csv"))[model=="all_input_forest"]
stopifnot(setequal(data$flight_id,original$flight_id))
check = original[match(data$flight_id, original$flight_id)]
stopifnot(all(data$fold==check$fold),all(data$departure_delay_minutes==check$actual))

vars = c("ctrl_hour","ctrl_week_sin","ctrl_week_cos","v18","v21","v22")
plain_formula = reformulate(vars,response="departure_delay_minutes")
make_spline_formula = function(df) as.formula(sprintf(
  "departure_delay_minutes ~ ns(ctrl_hour, df=%d) + ctrl_week_sin + ctrl_week_cos + ns(v18, df=%d) + v21 + ns(v22, df=%d)",df,df,df))
model_names = c("natural_spline","regression_tree","boosted_trees","subset_forest","bagged_trees","nearest_neighbors")
if (nzchar(requested_models)) {
  selected_models=trimws(strsplit(requested_models,",",fixed=TRUE)[[1]])
  if (any(!selected_models %in% model_names) || anyDuplicated(selected_models)) stop("Unknown or duplicate STUDY_MODELS value")
  model_names=selected_models
}
grids = list(natural_spline=c(3,5),regression_tree=c(0.0005,0.002,0.01),
             boosted_trees=c(50,150,300),subset_forest=c(25,100),bagged_trees=c(25,100),
             nearest_neighbors=c(25,100,250))

fit_bagged = function(train, leaf, seed, trees) {
  x=as.data.frame(train[, ..vars]); y=train$departure_delay_minutes
  forest=ranger::ranger(x=x,y=y,num.trees=trees,mtry=length(vars),
    min.node.size=2L*leaf,min.bucket=leaf,seed=seed,oob.error=FALSE,num.threads=4)
  nodes=forest_nodes(forest,x)
  widths=apply(nodes,2L,max)+1L
  offsets=c(0L,head(cumsum(widths),-1L))+1L
  support=sort(unique(y))
  counts=Matrix::sparseMatrix(i=rep(match(y,support),times=trees),
    j=as.vector(sweep(nodes,2L,offsets,"+")),x=1,dims=c(length(support),sum(widths)))
  totals=Matrix::colSums(counts)
  list(forest=forest,response="departure_delay_minutes",predictors=vars,support=support,
       leaf_mass=counts %*% Matrix::Diagonal(x=1/pmax(totals,1)),
       offsets=offsets,n_trees=trees,leaf_size=leaf)
}

fit_one = function(d, model_name, setting, seed, forest_trees=32L) {
  train = d$forest[d$train, c(vars,"departure_delay_minutes"),with=FALSE]
  if (model_name=="natural_spline") return(lm(make_spline_formula(setting),data=train))
  if (model_name=="regression_tree") return(rpart(plain_formula,data=train,method="anova",
    control=rpart.control(cp=setting,minbucket=25L,xval=0)))
  if (model_name=="nearest_neighbors") {
    x=as.matrix(train[, ..vars]); center=colMeans(x); spread=apply(x,2,sd)
    spread[!is.finite(spread) | spread==0]=1
    return(list(x=sweep(sweep(x,2,center,"-"),2,spread,"/"),y=train$departure_delay_minutes,
                center=center,spread=spread))
  }
  if (model_name=="boosted_trees") {
    set.seed(seed)
    return(gbm(plain_formula,data=train,distribution="gaussian",n.trees=setting,
               interaction.depth=2L,shrinkage=0.05,n.minobsinnode=25L,bag.fraction=1,
               train.fraction=1,verbose=FALSE))
  }
  if (model_name=="bagged_trees") return(fit_bagged(train,as.integer(setting),seed,forest_trees))
  fit_delay_forest(plain_formula,train,as.integer(setting),seed,forest_trees)
}
predict_location = function(model, model_name, d, rows, setting) {
  newdata = d$forest[rows, ..vars]
  if (model_name=="nearest_neighbors") {
    x=sweep(sweep(as.matrix(newdata),2,model$center,"-"),2,model$spread,"/")
    neighbors=FNN::get.knnx(model$x,x,k=as.integer(setting),algorithm="kd_tree")$nn.index
    return(rowMeans(matrix(model$y[neighbors],nrow=nrow(neighbors))))
  }
  if (model_name=="boosted_trees") return(as.numeric(predict(model,newdata,n.trees=setting)))
  as.numeric(predict(model,newdata))
}
score_one = function(d, model_name, setting, seed, forest_trees=32L) {
  model = fit_one(d,model_name,setting,seed,forest_trees)
  y = d$y[d$validation]
  if (model_name %in% c("subset_forest","bagged_trees")) {
    hold = d$forest[d$validation, c(vars,"departure_delay_minutes"),with=FALSE]
    predictions = score_delay_forest(model,hold)
    p = predictions$p15; mean_delay = predictions$mean; crps = predictions$crps
  } else {
    calibration = predict_location(model,model_name,d,d$calibration,setting)
    mean_delay = predict_location(model,model_name,d,d$validation,setting)
    residual = sort(d$y[d$calibration]-calibration)
    p = 1-findInterval(15-mean_delay,residual,left.open=TRUE)/length(residual)
    crps = NULL
  }
  event = y>=15
  data.table(n=length(y),SSE=sum((mean_delay-y)^2),SAE=sum(abs(mean_delay-y)),
             brier_sum=sum((p-event)^2),auc=auc(p,y),pairs=sum(event)*sum(!event),
             CRPS=if (is.null(crps)) distribution_scores(y,mean_delay,residual)[["CRPS"]] else mean(crps))
}

fold_file=file.path(result_dir,"outer_scores.csv")
tuning_file=file.path(result_dir,"inner_tuning.csv")
folds=if (file.exists(fold_file)) list(fread(fold_file)) else list()
tuning=if (file.exists(tuning_file)) list(fread(tuning_file)) else list()
completed=if (length(folds)) folds[[1]][, .N, by=outer_fold][N==length(model_names),outer_fold] else integer()
for (outer in 1:5) {
  if (outer %in% completed) {
    message("Outer fold ",outer,": retaining completed results")
    next
  }
  message("Outer fold ",outer,": preparing identical grouped splits")
  splits=lapply(setdiff(1:5,outer),function(inner) {
    available=setdiff(1:5,c(outer,inner)); cal=available[1]
    prepare_split(data[fold %in% setdiff(available,cal)],data[fold==cal],data[fold==inner])
  })
  remain=setdiff(1:5,outer); cal=remain[1]
  outer_data=prepare_split(data[fold %in% setdiff(remain,cal)],data[fold==cal],data[fold==outer])
  for (name in model_names) {
    if (length(folds) && any(vapply(folds,function(x) any(x$outer_fold==outer & x$model==name),logical(1)))) {
      message("  ",name,": retaining completed result")
      next
    }
    message("  tuning ",name)
    candidate_scores=rbindlist(lapply(grids[[name]],function(setting) {
      s=rbindlist(lapply(seq_along(splits),function(i)
        score_one(splits[[i]],name,setting,seed=7000L+outer*100L+i)))
      data.table(outer_fold=outer,model=name,setting=setting,AUC=weighted.mean(s$auc,s$pairs,na.rm=TRUE))
    }))
    tuning[[length(tuning)+1L]]=candidate_scores
    selected=candidate_scores[order(-AUC,setting)]$setting[1]
    result=score_one(outer_data,name,selected,seed=9000L+outer,forest_trees=64L)
    folds[[length(folds)+1L]]=cbind(data.table(outer_fold=outer,model=name,setting=selected),result)
    message("  ",name," complete; holdout AUC ",round(result$auc,3))
  }
  fwrite(rbindlist(tuning),file.path(result_dir,"inner_tuning.csv"))
  fwrite(rbindlist(folds),file.path(result_dir,"outer_scores.csv"))
}
scores=rbindlist(folds)
summary=scores[, .(n=sum(n),RMSE=sqrt(sum(SSE)/sum(n)),MAE=sum(SAE)/sum(n),
                     Brier=sum(brier_sum)/sum(n),AUC=weighted.mean(auc,pairs,na.rm=TRUE),
                     CRPS=weighted.mean(CRPS,n)),by=model]
baseline=fread(file.path(benchmark_dir,"performance.csv"))[model %in% c("best_first_linear","all_input_forest")]
summary=rbindlist(list(summary,baseline),use.names=TRUE)
fwrite(summary,file.path(result_dir,"model_comparison.csv"))
writeLines(capture.output(sessionInfo()),file.path(result_dir,"r_session.txt"))
print(summary)
