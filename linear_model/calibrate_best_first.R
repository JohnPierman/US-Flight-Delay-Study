# Refit the already selected outer-fold models exactly, to retain their
# out-of-fold probabilities and create a transparent calibration table.
# Run after best_first_61.R from the repository root.
lines=readLines("linear_model/best_first_61.R",warn=FALSE)
stop_line=grep("^selected = list\\(\\)",lines)
stopifnot(length(stop_line)==1L)
eval(parse(text=lines[seq_len(stop_line-1L)]),envir=.GlobalEnv)
selection=fread(file.path(out,"selected_by_fold.csv"))
tuning=fread(file.path(out,"forest_tuning.csv"))
predictions=list()
for (outer in 1:5) {
  message("Reconstructing held-out predictions for fold ",outer)
  remaining=setdiff(1:5,outer); cal=remaining[1]
  d=prepare_split(data[fold %in% setdiff(remaining,cal)],data[fold==cal],data[fold==outer])
  vars=selection[outer_fold==outer & !is.na(variable_id),variable_id]
  lin=linear_predict(d,vars)
  leaf=tuning[outer_fold==outer][order(-AUC,leaf)]$leaf[1]
  model=forest_fit(d,leaf,2487L+outer,64L)
  f=score_delay_forest(model,d$forest[d$validation])
  hold=data[fold==outer]
  predictions[[outer]]=rbind(
    data.table(flight_id=hold$flight_id,fold=outer,model="best_first_linear",
               actual=hold$departure_delay_minutes,p15=lin$p15,mean=lin$mean),
    data.table(flight_id=hold$flight_id,fold=outer,model="all_input_forest",
               actual=hold$departure_delay_minutes,p15=f$p15,mean=f$mean))
}
oof=rbindlist(predictions)
stopifnot(nrow(oof)==2*nrow(data),!anyDuplicated(oof,by=c("flight_id","model")))
fwrite(oof,file.path(out,"held_out_predictions.csv"))
calibration=oof[, .(n=.N,predicted=mean(p15),observed=mean(actual>=15)),
                by=.(model,bin=pmin(9L,floor(p15*10)))][order(model,bin)]
fwrite(calibration,file.path(out,"calibration_15.csv"))
png(file.path(out,"calibration_15.png"),width=1000,height=750,res=130)
plot(c(0,1),c(0,1),type="n",xlab="Mean predicted probability of delay >= 15 minutes",
     ylab="Observed fraction delayed >= 15 minutes",main="Held-out calibration by probability bin")
abline(0,1,lty=2,col="grey50")
for (model_name in c("best_first_linear","all_input_forest")) {
  values=calibration[model==model_name]
  points(values$predicted,values$observed,pch=if (model_name=="best_first_linear") 17 else 19,
         col=if (model_name=="best_first_linear") "#B44924" else "#255884")
}
legend("topleft",c("Linear","Forest"),pch=c(17,19),col=c("#B44924","#255884"),bty="n")
dev.off()
print(calibration)
