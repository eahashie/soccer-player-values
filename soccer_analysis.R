# Are soccer players worth their price?
# Predicts Transfermarkt's value for a player from his age, position, stats,
# league, club and contract, then lists the biggest gaps.

library(tidyverse)
library(glmnet)

# ---- Load the data ----
# Needs players.csv and appearances.csv (or .csv.gz) in the working folder.
# If they aren't there, a window opens. Pick the players file.
find_file <- function(name) list.files(pattern = paste0("^", name, "\\.csv"))[1]
if (is.na(find_file("players"))) setwd(dirname(file.choose()))

players <- read_csv(find_file("players"), show_col_types = FALSE)
appearances <- read_csv(find_file("appearances"), show_col_types = FALSE)
dir.create("plots", showWarnings = FALSE)

value_date <- as.Date("2026-06-12")   # last day of values in the data

# ---- 2025/26 season stats ----
season_games <- appearances |>
  filter(date >= "2025-07-01", date <= "2026-06-30")

season <- season_games |>
  group_by(player_id) |>
  summarise(
    minutes = sum(minutes_played),
    goals = sum(goals),
    assists = sum(assists),
    europe_minutes = sum(minutes_played[competition_id %in% c("CL", "EL")])
  )

# How often each club won, worked out from who scored in each game.
# Own goals aren't in this file, so a few results will be off.
club_wins <- season_games |>
  group_by(game_id, player_club_id) |>
  summarise(club_goals = sum(goals), .groups = "drop") |>
  group_by(game_id) |>
  filter(n() == 2) |>
  mutate(won = club_goals > min(club_goals)) |>
  group_by(player_club_id) |>
  summarise(club_win_rate = mean(won), club_games = n())

# The club each player played the most minutes for
main_club <- season_games |>
  group_by(player_id, player_club_id) |>
  summarise(m = sum(minutes_played), .groups = "drop") |>
  group_by(player_id) |>
  slice_max(m, n = 1, with_ties = FALSE) |>
  ungroup() |>
  left_join(club_wins, by = "player_club_id") |>
  select(player_id, club_win_rate)

# ---- One row per player, at least 900 minutes ----
model_data <- players |>
  inner_join(season, by = "player_id") |>
  left_join(main_club, by = "player_id") |>
  mutate(age = as.numeric(value_date - as.Date(date_of_birth)) / 365.25) |>
  filter(minutes >= 900, !is.na(market_value_in_eur), !is.na(age)) |>
  mutate(
    log_value = log(market_value_in_eur),
    goals_90 = goals / minutes * 90,
    assists_90 = assists / minutes * 90,
    league = fct_lump_n(current_club_domestic_competition_id, 12),
    league_full = fct_lump_min(current_club_domestic_competition_id, 50),
    caps = coalesce(international_caps, 0),
    club_win_rate = coalesce(club_win_rate, median(club_win_rate, na.rm = TRUE)),
    contract_known = !is.na(contract_expiration_date),
    contract_years = as.numeric(as.Date(contract_expiration_date) - value_date) / 365.25,
    contract_years = coalesce(pmax(contract_years, 0), 0)
  ) |>
  # Average caps of the player's teammates, a rough sign of a strong club
  group_by(current_club_id) |>
  mutate(teammate_caps = (sum(caps) - caps) / pmax(n() - 1, 1)) |>
  ungroup()

# ---- Split: 80% to learn from, 20% saved for the end ----
set.seed(6602)
train_rows <- sample(nrow(model_data), 0.8 * nrow(model_data))
train <- model_data[train_rows, ] |> filter(!is.na(league), !is.na(position))
test  <- model_data[-train_rows, ] |> filter(!is.na(league), !is.na(position))

# ---- Models to compare ----
model_1 <- log_value ~ poly(age, 2) + position + minutes +
  goals_90 + assists_90 + league
model_2 <- update(model_1, . ~ . + europe_minutes + caps + teammate_caps)
model_3 <- update(model_2, . ~ . + contract_years + contract_known)
model_4 <- update(model_3, . ~ . - league + league_full + club_win_rate)
model_5 <- update(model_4, . ~ . + goals_90:position)

formulas <- list(
  "1 basics" = model_1,
  "2 + Europe, caps, teammates" = model_2,
  "3 + contract" = model_3,
  "4 + club wins, more leagues" = model_4,
  "5 + goals by position" = model_5
)

# ---- 10-fold cross-validation, training players only ----
set.seed(6602)
folds <- sample(rep(1:10, length.out = nrow(train)))
rmse <- function(actual, predicted) sqrt(mean((actual - predicted)^2))

# Predicts every training player with a model that didn't see him
cv_predict <- function(f) {
  pred <- numeric(nrow(train))
  for (k in 1:10) {
    fit <- lm(f, data = train[folds != k, ])
    pred[folds == k] <- predict(fit, newdata = train[folds == k, ])
  }
  pred
}
cv_error <- sapply(formulas, function(f) rmse(train$log_value, cv_predict(f)))

# Ridge and lasso, using everything in model 5 and the same folds
x <- model.matrix(model_5, data = train)[, -1]
ridge <- cv.glmnet(x, train$log_value, alpha = 0, foldid = folds)
lasso <- cv.glmnet(x, train$log_value, alpha = 1, foldid = folds)
cv_error["ridge"] <- sqrt(min(ridge$cvm))
cv_error["lasso"] <- sqrt(min(lasso$cvm))

# ---- Final model, tested once on the saved 20% ----
final_formula <- model_5
final <- lm(final_formula, data = train)
test_pred <- predict(final, newdata = test)

# ---- Every player's value against what the model expected ----
results <- bind_rows(
  train |> mutate(pred = cv_predict(final_formula)),
  test |> mutate(pred = test_pred)
) |>
  mutate(value_m = market_value_in_eur / 1e6,
         model_m = exp(pred) / 1e6,
         times = model_m / value_m)

show_players <- function(d) {
  d |>
    transmute(name, club = str_trunc(current_club_name, 24), age = floor(age), position,
              value_m, model_m = round(model_m, 1)) |>
    head(10)
}
worth_5m <- results |> filter(value_m >= 5)
bargains <- worth_5m |> arrange(desc(times)) |> show_players()
overpriced <- worth_5m |> arrange(times) |> show_players()
write_csv(bargains, "bargains.csv")
write_csv(overpriced, "overpriced.csv")

# ---- Plots ----
theme_set(theme_minimal(base_size = 12))

p1 <- ggplot(model_data |> filter(!is.na(position)), aes(age, market_value_in_eur / 1e6)) +
  geom_point(alpha = 0.15) +
  geom_smooth(method = "gam", formula = y ~ s(x, bs = "cs")) +
  scale_y_log10() +
  facet_wrap(~position) +
  labs(x = "Age", y = "Value (millions of euros, log scale)",
       title = "Player value by age and position, June 2026")

p2 <- ggplot(results, aes(model_m, value_m)) +
  geom_point(alpha = 0.15) +
  geom_abline(linetype = "dashed") +
  scale_x_log10(breaks = c(0.1, 1, 10, 100), labels = c("0.1", "1", "10", "100")) +
  scale_y_log10(breaks = c(0.1, 1, 10, 100), labels = c("0.1", "1", "10", "100")) +
  labs(x = "What the model expected (millions of euros)",
       y = "Transfermarkt value (millions of euros)",
       title = "Model against actual value",
       subtitle = "Players below the line are valued lower than the model expected")

p3 <- ggplot(tibble(fitted = fitted(final), residual = resid(final)),
             aes(fitted, residual)) +
  geom_point(alpha = 0.15) +
  geom_hline(yintercept = 0, linetype = "dashed") +
  geom_smooth(method = "gam", formula = y ~ s(x, bs = "cs"), se = FALSE) +
  labs(x = "Predicted log value", y = "Error", title = "Residuals for the final model")

ggsave("plots/age.png", p1, width = 8, height = 6, bg = "white")
ggsave("plots/model_vs_actual.png", p2, width = 7, height = 6, bg = "white")
ggsave("plots/residuals.png", p3, width = 7, height = 5, bg = "white")

# ---- Results ----
cat("\n===== RESULTS =====\n")
cat("Players:", nrow(model_data), " train:", nrow(train), " test:", nrow(test), "\n\n")
cat("Cross-validation error (lower is better)\n")
print(round(cv_error, 3))
cat("\nFinal test: error", round(rmse(test$log_value, test_pred), 3),
    " R-squared", round(1 - sum((test$log_value - test_pred)^2) /
                          sum((test$log_value - mean(test$log_value))^2), 3), "\n")
cat("\nEffect of a few things, as % change in value\n")
b <- coef(final)
print(round(100 * (exp(c(
  "500 more minutes" = 500 * b[["minutes"]],
  "1 more contract year" = b[["contract_years"]],
  "10 more caps" = 10 * b[["caps"]],
  "club wins 10 points more often" = 0.1 * b[["club_win_rate"]]
)) - 1), 1))
cat("\nPossible bargains\n");   print(as.data.frame(bargains))
cat("\nPossibly overpriced\n"); print(as.data.frame(overpriced))
