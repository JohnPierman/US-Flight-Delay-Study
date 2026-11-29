require(glmnet)
library(DBI)
library(duckdb)

model_data = readRDS(
  "model_data.rds"
)

# check if data has been transferred properly
table(model_data$fold)
prop.table(
  table(model_data$delayed)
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

# using auc to select model. auc reports how likely the model is to properly assign
# delayed observation a higher probability than that of a non-delay (i.e is the
# model properly ranking delayed observations).
fit = cv.glmnet(
  train_valX,
  train_valY,
  family = "binomial",
  alpha = 1,
  foldid = train_val$fold,
  type.measure = "auc"
)

plot(fit)

coef(fit,s = 'lambda.min')

# preferred fit. Removes most features
coef(fit,s = 'lambda.1se')


# testing model
probabilities1 =
  predict(
    fit,
    newx = testingX,
    s = "lambda.min",
    type = "response"
  )

auc(
  testingY,
  as.vector(probabilities1)
)

probabilities2 =
  predict(
    fit,
    newx = testingX,
    s = "lambda.1se",
    type = "response"
  )

auc(
  testingY,
  as.vector(probabilities2)
)

# very little difference in auc for the two fits, the second fit should be chosen.

# brier score (penalizes extreme mismatches in fitted probabilities and actual class)
mean(
  (as.vector(probabilities2) - testingY)^2
)

