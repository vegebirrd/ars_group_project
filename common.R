# Shared data loader, winsorization, and regression table helpers.

# Windows include the review date in week 1. Keep the original outcome
# column names for existing panels, and use weeks for all public labels.
PERIOD_LAB <- c(short = 'Week 1', medium = 'Weeks 2-4', long = 'Weeks 5-8')
PERIOD_ORDER <- names(PERIOD_LAB)
PERIOD_OUTCOMES <- paste0('y_', PERIOD_ORDER)
ENDPOINT_LAB <- unname(PERIOD_LAB[c('short', 'long')])

VAL_LEVELS <- c('Very negative (<=5)', 'Negative (5-7]', 'Positive (7-8.5]', 'Very positive (>8.5)')
VAL_COLS   <- paste0('v', seq_along(VAL_LEVELS))

winsor <- function(x, p = c(0.01, 0.99)) {
  qs <- quantile(x, probs = p, na.rm = TRUE)
  pmin(pmax(x, qs[1]), qs[2])
}

coef_table <- function(fit, label, extra = list(), include_r2 = TRUE) {
  ct <- as.data.frame(coeftable(fit))
  out <- data.frame(
    model = label, term = rownames(ct),
    estimate = ct[[1]], se = ct[[2]], t = ct[[3]], p_value = ct[[4]],
    n_events = nobs(fit), row.names = NULL
  )
  if (include_r2) out$r2 <- as.numeric(r2(fit, type = 'r2'))[1]
  for (nm in names(extra)) out[[nm]] <- extra[[nm]]
  out
}

load_events <- function(path = 'data/processed/events.csv') {
  d <- read.csv(path, na.strings = '')
  stopifnot(!anyDuplicated(d$reviewid), all(d$bnm %in% 0:1))
  d$year <- factor(d$year)
  d$genre_group <- factor(d$genre_group)
  d$isolated_56d <- as.logical(toupper(as.character(d$isolated_56d)))
  d$valence <- cut(d$score, c(-Inf, 5, 7, 8.5, Inf), labels = VAL_LEVELS)
  for (j in seq_along(VAL_LEVELS)) d[[VAL_COLS[j]]] <- as.integer(d$valence == VAL_LEVELS[j])
  d
}

# One selection rule for the estimators and both sets of figures. Each model
# then drops only rows missing its own outcome or extra covariates.
analysis_sample <- function(d = load_events()) {
  subset(d, isolated_56d & complete.cases(y_short, pre_log, pretrend, score, is_reissue))
}

# Keep artist/album names such as "NA" intact. Missing numeric cells are blank.
load_charts <- function(path = 'data/processed/billboard_events.csv') {
  b <- read.csv(path, na.strings = '')
  stopifnot(!anyDuplicated(b$reviewid))
  b$chart_weeks_available <- as.logical(b$chart_weeks_available)
  subset(b, chart_weeks_available)
}

# Cluster-robust standard error of an unweighted event-day mean.
mean_se <- function(x, id) {
  sums <- rowsum(x - mean(x), id)
  g <- nrow(sums)
  if (g < 2) return(NA_real_)
  sqrt(g / (g - 1) * sum(sums^2)) / length(x)
}

# Linear contrast, allowing for fixest versions that wrap I(x^2) twice.
combo <- function(fit, w) {
  nm <- names(w)
  missing <- !nm %in% names(coef(fit))
  nm[missing] <- sub('^I[(](I[(].*[)])[)]$', '\\1', nm[missing])
  stopifnot(all(nm %in% names(coef(fit))))
  b <- coef(fit)[nm]
  V <- vcov(fit)[nm, nm, drop = FALSE]
  est <- sum(b * w)
  se <- sqrt(as.numeric(t(w) %*% V %*% w))
  data.frame(est = est, se = se, lo = est - 1.96 * se, hi = est + 1.96 * se)
}
