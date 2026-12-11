# Linear Models

library(glmnet)
library(pROC)
library(knitr)
library(kableExtra)
library(ggplot2)
library(dplyr)
library(zoo)

# ---- Data Prep ----

model_data = readRDS(
  "linear_model_data.rds"
)

# splitting data
train_val =
  subset(
    model_data,
    temporal_split == "train_2023_2024"
  )

testing_data =
  subset(
    model_data,
    temporal_split == "test_2025"
  )

weather = c(
  "predictive_origin_temperature_c",
  "predictive_origin_wind_speed_kt",
  "predictive_origin_visibility_m",
  "predictive_origin_precipitation_mm",
  "predictive_origin_cloud_ceiling_ft",
  "predictive_origin_relative_humidity_pct",
  "predictive_origin_wind_gust_kt"
)

# impute missing weather variables
for(v in weather){
  
  med =
    median(
      train_val[[v]],
      na.rm = TRUE
    )
  
  train_val[[v]][
    is.na(train_val[[v]])
  ] = med
  
  testing_data[[v]][
    is.na(testing_data[[v]])
  ] = med
}

# setting up model construction

predictors = c(
  
  # schedule
  "departure_hour",
  "season_sin",
  "season_cos",
  
  # route
  "Distance",
  "CRSElapsedTime",
  
  # operational congestion
  "origin_previous_3hr_avg_delay",
  "origin_previous_3hr_flight_count",
  "origin_cumulative_daily_delay",
  "origin_cumulative_daily_flight_count",
  
  # weather
  "predictive_origin_temperature_c",
  "predictive_origin_wind_speed_kt",
  "predictive_origin_visibility_m",
  "predictive_origin_precipitation_mm",
  "predictive_origin_cloud_ceiling_ft",
  "predictive_origin_relative_humidity_pct",
  "predictive_origin_wind_gust_kt",
  
  # missingness flags
  "temp_missing",
  "wind_missing",
  "visibility_missing",
  "precipitation_missing",
  "ceiling_missing",
  "humidity_missing",
  "wind_gust_missing",
  "prev3hr_missing",
  
  # factors
  "Origin",
  "Reporting_Airline"
)
length(predictors)

# re-combine all data with imputed weather
all_data = rbind(
  train_val,
  testing_data
)

allX = model.matrix(
  delayed ~ 0 + .,
  data = all_data[
    ,
    c("delayed", predictors)
  ]
)

train_rows =
  all_data$temporal_split ==
  "train_2023_2024"

test_rows =
  all_data$temporal_split ==
  "test_2025"


train_valX =
  allX[train_rows, ]
train_valY = train_val$delayed


testingX =
  allX[test_rows, ]
testingY = testing_data$delayed

# ---- Unregularized Logistic ----
fit_base = glmnet(train_valX,
                  train_valY,
                  family = 'binomial',
                  alpha = 0,
                  lambda = 0
                  )

length(coef(fit_base))
# length = 382 variables (+ intercept)

prob_base =
  predict(
    fit_base,
    newx = testingX,
    type = "response"
  )

# ---- LASSO model ----
fit_LASSO = cv.glmnet(
  train_valX,
  train_valY,
  family = "binomial",
  alpha = 1,
  foldid = train_val$fold,
  type.measure = "auc"
)


coef_min = coef(fit_LASSO, s = 'lambda.min')
length(coef_min[coef_min[,1] != 0])
# length = 19 variables + 172 airport/airline variables (+ intercept)

coef_1se = coef(fit_LASSO,s = 'lambda.1se')
length(coef_1se[coef_1se[,1] != 0])
# length = 12 variables + 15 airport/airline variables (+ intercept)

# fitted probabilities
prob_LASSO =
  predict(
    fit_LASSO,
    newx = testingX,
    s = "lambda.1se",
    type = "response"
  )

# tuning plot
lasso_results <- data.frame(
  lambda = fit_LASSO$lambda,
  mean_auc = fit_LASSO$cvm,
  n_variables = fit_LASSO$nzero
)

ggplot(
  lasso_results,
  aes(x = log(lambda), y = mean_auc)
) +
  geom_line(
    color = "#247BA0",
    linewidth = 1
  ) +
  geom_point(
    color = "#247BA0",
    size = 1.5
  ) +
  
  geom_vline(
    aes(
      xintercept = log(fit_LASSO$lambda.min),
      color = "Optimal Lambda",
      linetype = "Optimal Lambda"
    ),
    linewidth = 0.8
  ) +
  
  geom_vline(
    aes(
      xintercept = log(fit_LASSO$lambda.1se),
      color = "One SE Lambda",
      linetype = "One SE Lambda"
    ),
    linewidth = 0.8
  ) +
  
  scale_color_manual(
    values = c(
      "Optimal Lambda" = "red",
      "One SE Lambda" = "darkgreen"
    )
  ) +
  
  scale_linetype_manual(
    values = c(
      "Optimal Lambda" = "dashed",
      "One SE Lambda" = "dotted"
    )
  ) +
  
  labs(
    title = "LASSO Logistic Regression",
    subtitle = "5-Fold Cross-Validated AUC",
    x = expression(log(lambda)),
    y = "Mean Validation AUC",
    color = NULL,
    linetype = NULL
  ) +
  
  theme_minimal(base_size = 12) +
  
  theme(
    legend.position = "top",
    legend.direction = "horizontal"
  )

# ---- Forward Selection Model ----

predictors_subset = c(
  
  # schedule
  "departure_hour",
  "season_sin",
  "season_cos",
  
  # route
  "Distance",
  "CRSElapsedTime",
  
  # operational congestion
  "origin_previous_3hr_avg_delay",
  "origin_previous_3hr_flight_count",
  "origin_cumulative_daily_delay",
  "origin_cumulative_daily_flight_count",
  
  # weather
  "predictive_origin_temperature_c",
  "predictive_origin_wind_speed_kt",
  "predictive_origin_visibility_m",
  "predictive_origin_precipitation_mm",
  "predictive_origin_cloud_ceiling_ft",
  "predictive_origin_relative_humidity_pct",
  "predictive_origin_wind_gust_kt",
  
  # missingness flags
  "temp_missing",
  "wind_missing",
  "visibility_missing",
  "precipitation_missing",
  "ceiling_missing",
  "humidity_missing",
  "wind_gust_missing",
  "prev3hr_missing"
)

K <- 10 # potential subsets
auc <- matrix(0, nrow = K, ncol = 5)


selected <- character(0)
remaining <- predictors_subset


for(k in 1:K){
  print(k)
  best_mean_auc <- -Inf
  best_fold_auc <- NULL
  best_var <- NULL
  
  for(v in remaining){
    print(v)
    vars <- c(selected, v)
    
    fold_auc <- numeric(5)
    
    for(fold in 1:5){
      
      train_fold <- train_val[train_val$fold != fold, ]
      valid_fold <- train_val[train_val$fold == fold, ]
      
      fit <- glm(
        as.formula(
          paste(
            "delayed ~",
            paste(vars, collapse = " + ")
          )
        ),
        family = binomial,
        data = train_fold
      )
      
      prob <- predict(
        fit,
        newdata = valid_fold,
        type = "response"
      )
      
      fold_auc[fold] <-
        as.numeric(
          pROC::auc(
            valid_fold$delayed,
            prob,
            quiet = TRUE
          )
        )
    }
    
    mean_auc <- mean(fold_auc)
    
    if(mean_auc > best_mean_auc){
      
      best_mean_auc <- mean_auc
      best_fold_auc <- fold_auc
      best_var <- v
    }
  }
  
  selected <- c(selected, best_var)
  
  remaining <- setdiff(
    remaining,
    best_var
  )
  
  auc[k, ] <- best_fold_auc
}

fold_auc = apply(auc, 1, mean)
best_k = which.max(fold_auc)

# Calculate standard error
fold_SE = apply(auc, 1, sd)
fold_SE = fold_SE/sqrt(5)

threshold = fold_auc[best_k] - fold_SE[best_k]
chosen_k = min(which(fold_auc > threshold))


# forward selection chosen variables
selected[1:chosen_k]

# forward selection fit
fit_fs <- glm(
  as.formula(
    paste(
      "delayed ~",
      paste(selected[1:chosen_k], collapse = " + ")
    )
  ),
  family = binomial,
  data = train_val
)
coef(fit_fs)

# fitted probabilities
prob_fs =
  predict(
    fit_fs,
    newdata = testing_data,
    type = "response"
  )

# tuning plot
plot_data <- data.frame(
  k = 1:10,
  AUC = fold_auc
)

ggplot(plot_data, aes(x = k, y = AUC)) +
  geom_line(color = "#247BA0", linewidth = 1) +
  geom_point(color = "#247BA0", size = 2.5) +
  geom_errorbar(
    aes(ymin = 0.65, ymax = 0.67),
    width = 0.2,
    color = "#247BA0"
  ) +
  
    geom_hline(
    yintercept = threshold,
    linetype = "dashed",
    color = "red",
    linewidth = 0.8
  ) +
  geom_vline(
    xintercept = chosen_k,
    linetype = "dotted",
    color = "darkgreen",
    linewidth = 0.8
  ) +
  annotate(
    "point",
    x = chosen_k,
    y = fold_auc[chosen_k],
    color = "darkgreen",
    size = 3.5
  ) +
    annotate(
    "text",
    x = 10,
    y = threshold,
    label = paste0(
      "1-SE Threshold = ",
      round(threshold, 4)
    ),
    color = "red",
    hjust = 2,
    vjust = -0.5,
    size = 3
  ) +

  scale_x_continuous(
    breaks = 1:10
  ) +
  labs(
    title = "Forward Selection Logistic Regression",
    subtitle = "5-Fold Cross-Validated AUC",
    x = "Number of Selected Predictors (k)",
    y = "Mean Validation AUC"
  ) +
  theme_minimal(base_size = 12)

# ---- Linear Regression (fs inputs) ----

# "origin_previous_3hr_avg_delay" ,   "prev3hr_missing" , 
# "predictive_origin_precipitation_mm"

final_fit = lm(departure_delay_minutes ~ 
                 origin_previous_3hr_avg_delay + prev3hr_missing +
                 predictive_origin_precipitation_mm,
               data = train_val)

testingY_final = testing_data$departure_delay_minutes
yHat_final = predict(final_fit, newdata = testing_data)

RMSE = sqrt(mean((testingY_final - yHat_final)^2))
MAE = mean(abs(testingY_final - yHat_final))

# ---- Linear Regression (LASSO inputs) ----

# obtain non-zero coefficients 
coef_lasso <- coef(fit_LASSO, s = "lambda.1se")

selected_vars <- rownames(coef_lasso)[
  as.vector(coef_lasso != 0)
]

selected_vars <- setdiff(selected_vars, "(Intercept)")
selected_vars

train_valX_LASSO <- train_valX[, selected_vars, drop = FALSE]

LASSO_train_df <- data.frame(
  delay_minutes = train_val$departure_delay_minutes,
  train_valX_LASSO 
)


# fit model
final_fit2 <- lm(
  delay_minutes ~ .,
  data = LASSO_train_df
)

testingX_LASSO <- as.data.frame(testingX[, selected_vars, drop = FALSE])

yHat_final2 = predict(final_fit2, newdata = testingX_LASSO)

RMSE2 = sqrt(mean((testingY_final - yHat_final2)^2))
MAE2 = mean(abs(testingY_final - yHat_final2))

# ---- Results ----

# Evaluation function
evaluate_model <- function(actual, predicted) {
  # INPUTS:
  # actual - a given observations class (non-delay or delay)
  # predicted - the model's fitted probability
  c(
    AUC = as.numeric(
      auc(roc(actual, predicted,
              levels = c(0, 1),
              direction = "<",
              quiet = TRUE))
    ),
    Brier = mean((actual - predicted)^2)
  )
  # OUTPUT:
  # The evaluated AUC and Brier score
}

# creating a table for logistic regression models and their metrics
results <- rbind(
  "Unregularized Logistic" = evaluate_model(
    testingY, as.vector(prob_base)
  ),
  "LASSO Logistic" = evaluate_model(
    testingY, as.vector(prob_LASSO)
  ),
  "Forward Selection Logistic" = evaluate_model(
    testingY, as.vector(prob_fs)
  )
)

results <- as.data.frame(results)

results |>
  kable(
    digits = 4,
    col.names = c("Model","AUC", "Brier Score"),
    caption = "Logistic Regression Model Metrics"
  ) |>
  kable_styling(
    bootstrap_options = c("striped", "hover"),
    full_width = FALSE,
    position = "center"
  )

# creating table for Linear Regression models

# Calculate metrics
predicted_delay_pct <- mean(yHat_final > 15) * 100
predicted_delay_pct2 <- mean(yHat_final2 > 15) * 100

actual_delay_pct <- mean(testingY_final > 15) * 100

# three variable model
results_3var <- data.frame(
  Metric = c(
    "RMSE",
    "MAE",
    "Predicted delays > 15 min",
    "Actual delays > 15 min"
  ),
  Value = c(
    sprintf("%.2f min", RMSE),
    sprintf("%.2f min", MAE),
    sprintf("%.2f%%", predicted_delay_pct),
    sprintf("%.2f%%", actual_delay_pct)
  )
)

results_3var |>
  knitr::kable(
    caption = " Three Variables Linear Regression Performance on Test Data",
    align = c("l", "r")
  ) |>
  kableExtra::kable_styling(
    bootstrap_options = c("striped", "hover"),
    full_width = FALSE,
    position = "center"
  )

# LASSO variable model
results_LASSOvar <- data.frame(
  Metric = c(
    "RMSE",
    "MAE",
    "Predicted delays > 15 min",
    "Actual delays > 15 min"
  ),
  Value = c(
    sprintf("%.2f min", RMSE2),
    sprintf("%.2f min", MAE2),
    sprintf("%.2f%%", predicted_delay_pct2),
    sprintf("%.2f%%", actual_delay_pct)
  )
)

results_LASSOvar |>
  knitr::kable(
    caption = " LASSO Variables Linear Regression Performance on Test Data",
    align = c("l", "r")
  ) |>
  kableExtra::kable_styling(
    bootstrap_options = c("striped", "hover"),
    full_width = FALSE,
    position = "center"
  )

# ---- Distribution Plot (fs inputs) ---- 
actual_mean <- mean(testingY_final, na.rm = TRUE)

# Create distribution data
delay_dist <- data.frame(
  Delay = c(yHat_final, testingY_final),
  Type = rep(
    c("Predicted", "Actual"),
    c(length(yHat_final), length(testingY_final))
  )
)

# Create one-minute bins
binned <- delay_dist |>
  mutate(
    Delay = round(Delay)
  ) |>
  count(Type, Delay) |>
  group_by(Type) |>
  mutate(
    Density = 100 * n / sum(n)
  ) |>
  ungroup()

# Complete missing bins and smooth
binned <- binned |>
  tidyr::complete(
    Type,
    Delay = seq(
      min(binned$Delay),
      max(binned$Delay),
      by = 1
    ),
    fill = list(Density = 0)
  ) |>
  arrange(Type, Delay) |>
  group_by(Type) |>
  mutate(
    Smoothed = zoo::rollmean(
      Density,
      k = 5,
      fill = NA,
      align = "center"
    )
  ) |>
  ungroup()

# plot

ggplot(binned, aes(x = Delay, y = Smoothed)) +
  
  # Shaded predicted distribution
  geom_area(
    data = subset(binned, Type == "Predicted"),
    fill = "#247BA0",
    alpha = 0.20
  ) +
  
  # Predicted distribution
  geom_line(
    data = subset(binned, Type == "Predicted"),
    aes(color = "Predicted", linetype = "Predicted"),
    linewidth = 1.1
  ) +
  
  # Actual distribution
  geom_line(
    data = subset(binned, Type == "Actual"),
    aes(color = "Actual", linetype = "Actual"),
    linewidth = 1.1
  ) +
  
  # Actual mean
  geom_vline(
    aes(
      xintercept = actual_mean,
      color = "Actual Mean",
      linetype = "Actual Mean"
    ),
    linewidth = 1
  ) +
  
  scale_color_manual(
    values = c(
      "Predicted" = "#176B91",
      "Actual" = "#14283F",
      "Actual Mean" = "darkred"
    ),
    breaks = c("Predicted", "Actual", "Actual Mean")
  ) +
  
  scale_linetype_manual(
    values = c(
      "Predicted" = "solid",
      "Actual" = "dotted",
      "Actual Mean" = "dashed"
    ),
    breaks = c("Predicted", "Actual", "Actual Mean")
  ) +
  
  coord_cartesian(xlim = c(-30, 160)) +
  
  labs(
    title = "Predicted and Observed Departure Delays",
    x = "Departure Delay (minutes)",
    y = "Density (% per minute)",
    color = NULL,
    linetype = NULL
  ) +
  
  theme_minimal(base_size = 12) +
  
  theme(
    legend.position = "inside",
    legend.position.inside = c(0.98, 0.98),
    legend.justification = c(1, 1),
    legend.direction = "vertical",
    legend.title = element_blank(),
    legend.background = element_blank()
  )


# ---- Distribution Plot (LASSO inputs) ---- 

# Create distribution data
delay_dist2 <- data.frame(
  Delay = c(yHat_final2, testingY_final),
  Type = rep(
    c("Predicted", "Actual"),
    c(length(yHat_final2), length(testingY_final))
  )
)

# Create one-minute bins
binned <- delay_dist2 |>
  mutate(
    Delay = round(Delay)
  ) |>
  count(Type, Delay) |>
  group_by(Type) |>
  mutate(
    Density = 100 * n / sum(n)
  ) |>
  ungroup()

# Complete missing bins and smooth
binned <- binned |>
  tidyr::complete(
    Type,
    Delay = seq(
      min(binned$Delay),
      max(binned$Delay),
      by = 1
    ),
    fill = list(Density = 0)
  ) |>
  arrange(Type, Delay) |>
  group_by(Type) |>
  mutate(
    Smoothed = zoo::rollmean(
      Density,
      k = 5,
      fill = NA,
      align = "center"
    )
  ) |>
  ungroup()


# plot

ggplot(binned, aes(x = Delay, y = Smoothed)) +
  
  # Shaded predicted distribution
  geom_area(
    data = subset(binned, Type == "Predicted"),
    fill = "#247BA0",
    alpha = 0.20
  ) +
  
  # Predicted distribution
  geom_line(
    data = subset(binned, Type == "Predicted"),
    aes(color = "Predicted", linetype = "Predicted"),
    linewidth = 1.1
  ) +
  
  # Actual distribution
  geom_line(
    data = subset(binned, Type == "Actual"),
    aes(color = "Actual", linetype = "Actual"),
    linewidth = 1.1
  ) +
  
  # Actual mean
  geom_vline(
    aes(
      xintercept = actual_mean,
      color = "Actual Mean",
      linetype = "Actual Mean"
    ),
    linewidth = 1
  ) +
  
  scale_color_manual(
    values = c(
      "Predicted" = "#176B91",
      "Actual" = "#14283F",
      "Actual Mean" = "darkred"
    ),
    breaks = c("Predicted", "Actual", "Actual Mean")
  ) +
  
  scale_linetype_manual(
    values = c(
      "Predicted" = "solid",
      "Actual" = "dotted",
      "Actual Mean" = "dashed"
    ),
    breaks = c("Predicted", "Actual", "Actual Mean")
  ) +
  
  coord_cartesian(xlim = c(-30, 160)) +
  
  labs(
    title = "Predicted and Observed Departure Delays",
    x = "Departure Delay (minutes)",
    y = "Density (% per minute)",
    color = NULL,
    linetype = NULL
  ) +
  
  theme_minimal(base_size = 12) +
  
  theme(
    legend.position = "inside",
    legend.position.inside = c(0.98, 0.98),
    legend.justification = c(1, 1),
    legend.direction = "vertical",
    legend.title = element_blank(),
    legend.background = element_blank()
  )
