# Cyclic ISO-week controls. The 52.1775-week average Gregorian year places
# week 53 close to week 1 without treating them as far-apart categories.
week_season_terms = function(flight_day) {
  day = as.Date(flight_day)
  if (anyNA(day)) stop("Each flight needs a valid local calendar date.")
  week = data.table::isoweek(day)
  angle = 2 * pi * (week - 1) / (365.2425 / 7)
  data.frame(week_of_year = week, season_sin = sin(angle), season_cos = cos(angle))
}
