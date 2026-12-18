# Review score heterogeneity by prior popularity and genre.
# Keep rq2 filenames and model IDs for compatibility with existing analysis scripts.
# The BNM design is estimated in identification.R.
library(fixest)

script_dir <- dirname(c(sub('^--file=', '', grep('^--file=', commandArgs(FALSE), value = TRUE)), '.')[1])
setwd(normalizePath(script_dir)); source('common.R')
dir.create('outputs', showWarnings = FALSE)

main_all <- analysis_sample()
main_all <- subset(main_all, !is.na(pop_log))
main <- subset(main_all, is_reissue == 0)
main$abs_short_wins <- winsor(main$abs_short)

cat(sprintf('Popularity sample | New releases: %d (%d artists) | cor(pop_log, pre_log) = %.3f\n',
            nrow(main), length(unique(main$artist_cluster)),
            cor(main$pop_log, main$pre_log)))

# 1. Score x prior popularity (short, long, persistence, absolute)
pop_rows <- list()
for (y in c('y_short', 'y_long', 'y_persistence', 'abs_short', 'abs_short_wins')) {
  sam <- main[!is.na(main[[y]]), ]
  fit <- feols(as.formula(paste(y, '~ score * pop_log + I(score^2) + pre_log + pretrend | year + genre_group')),
               data = sam, vcov = ~artist_cluster)
  pop_rows[[length(pop_rows) + 1]] <- coef_table(
    fit, paste0('RQ2_pop_', y), list(sample = 'new_releases', outcome = y))
}

# Collinearity robustness: omit pre_log (r = 0.97 with pop_log) on y_short.
fit_nopre <- feols(y_short ~ score * pop_log + I(score^2) + pretrend | year + genre_group,
                   data = main[!is.na(main$y_short), ], vcov = ~artist_cluster)
pop_rows[[length(pop_rows) + 1]] <- coef_table(
  fit_nopre, 'RQ2_pop_y_short_noPreLog', list(sample = 'new_releases_no_prelog', outcome = 'y_short'))

# Pooled-sample robustness controlling for reissue indicator.
fit_pool <- feols(y_short ~ score * pop_log + I(score^2) + is_reissue + pre_log + pretrend | year + genre_group,
                  data = main_all[!is.na(main_all$y_short), ], vcov = ~artist_cluster)
pop_rows[[length(pop_rows) + 1]] <- coef_table(
  fit_pool, 'RQ2_pop_all_ctrlReissue', list(sample = 'all_ctrl_reissue', outcome = 'y_short'))

write.csv(do.call(rbind, pop_rows), 'outputs/rq2_popularity.csv', row.names = FALSE)

# 2. Valence x prior popularity
valence_pop_fit <- function(y, ref_label = 'Negative (5-7]', dat = main) {
  keep <- setdiff(VAL_COLS, VAL_COLS[which(VAL_LEVELS == ref_label)])
  inter <- paste0(keep, ':pop_log')
  f <- as.formula(paste(y, '~',
                        paste(c(keep, 'pop_log', inter, 'pre_log', 'pretrend'), collapse = ' + '),
                        '| year + genre_group'))
  feols(f, data = dat[!is.na(dat[[y]]), ], vcov = ~artist_cluster)
}

vp_rows <- lapply(c('y_short', 'y_long', 'y_persistence', 'abs_short_wins'), function(y) {
  coef_table(valence_pop_fit(y, 'Negative (5-7]', dat = main),
             paste0('RQ2_val_pop_', y),
             list(outcome = y, reference = 'Negative (5-7]'))
})
write.csv(do.call(rbind, vp_rows), 'outputs/rq2_valence_popularity.csv', row.names = FALSE)

# 3. Descriptive gains by within-year popularity quartile
g <- subset(main, !is.na(y_short))
g$pop_quartile <- ave(g$pop_log, g$year, FUN = function(x) {
  pmin(4L, as.integer(ceiling(4 * rank(x, ties.method = 'average') / length(x))))
})
q_summary <- do.call(rbind, lapply(1:4, function(q) {
  z <- g[g$pop_quartile == q, ]
  data.frame(
    pop_quartile = q,
    n_events = nrow(z),
    mean_pop_log = mean(z$pop_log, na.rm = TRUE),
    y_short_mean = mean(z$y_short, na.rm = TRUE),
    y_short_median = median(z$y_short, na.rm = TRUE),
    growth_pct_median = 100 * median(expm1(z$y_short), na.rm = TRUE),
    y_long_mean = mean(z$y_long, na.rm = TRUE),
    abs_short_mean = mean(z$abs_short, na.rm = TRUE),
    abs_short_wins = mean(z$abs_short_wins, na.rm = TRUE),
    abs_short_median = median(z$abs_short, na.rm = TRUE)
  )
}))
write.csv(q_summary, 'outputs/rq2_popularity_quartiles.csv', row.names = FALSE)

# 4. Genre heterogeneity (pooled score x genre_group interaction)
fit_genre <- feols(y_short ~ score * genre_group + I(score^2) + pop_log + pre_log + pretrend | year,
                   data = g, vcov = ~artist_cluster)
write.csv(coef_table(fit_genre, 'RQ2_genre_pooled', list(reference = levels(g$genre_group)[1])),
          'outputs/rq2_genre.csv', row.names = FALSE)

# Compare the same score bands as Study 1A within each genre. Use all
# genres to fit the model, and choose the three largest by review count
# for the compact poster comparison.
size <- sort(table(droplevels(g$genre_group)), decreasing = TRUE)
largest <- names(size)[1:3]
by_genre <- g
by_genre$genre_group <- relevel(droplevels(g$genre_group), ref = largest[1])
# Jazz has no scores <= 5. Leave any empty cell unestimated below.
band_genre <- feols(y_short ~ (v1 + v3 + v4) * genre_group +
                      pop_log + pre_log + pretrend | year,
                    data = by_genre, vcov = ~artist_cluster, notes = FALSE)
stopifnot(nobs(band_genre) == nrow(g))
genre_contrasts <- do.call(rbind, lapply(names(size), function(genre) {
  z <- by_genre[by_genre$genre_group == genre, ]
  do.call(rbind, lapply(c('v1', 'v3', 'v4'), function(band) {
    in_band <- z[[band]] == 1
    n <- sum(in_band)
    out <- data.frame(est = NA_real_, se = NA_real_, lo = NA_real_, hi = NA_real_)
    if (n > 0 && sum(z$v2) > 0) {
      w <- setNames(1, band)
      if (genre != largest[1]) w[paste0(band, ':genre_group', genre)] <- 1
      out <- combo(band_genre, w)
    }
    data.frame(genre, band, n_genre = nrow(z), n_band = n, n_ref = sum(z$v2),
               artists_in_band = length(unique(z$artist_cluster[in_band])),
               top_three = genre %in% largest, out)
  }))
}))
write.csv(genre_contrasts, 'outputs/rq2_genre_bands.csv', row.names = FALSE)

# Joint tests compare genre contrasts using their full artist-clustered
# covariance matrix. The continuous-score test retains the older estimand.
genre_test <- function(fit, pattern, band, scope) {
  test <- wald(fit, keep = pattern, print = FALSE)
  data.frame(band, scope, f_stat = test$stat, df1 = test$df1, df2 = test$df2,
             p_value = test$p, n_events = nobs(fit))
}
genre_tests <- list(genre_test(fit_genre, '^score:genre_group', 'score', 'all'))
for (band in c('v1', 'v3', 'v4')) {
  prefix <- paste0('^', band, ':genre_group')
  genre_tests[[length(genre_tests) + 1]] <- genre_test(band_genre, prefix, band, 'all')
  top_terms <- paste0(prefix, '(', paste(largest[-1], collapse = '|'), ')$')
  genre_tests[[length(genre_tests) + 1]] <- genre_test(band_genre, top_terms, band, 'top_three')
}
write.csv(do.call(rbind, genre_tests), 'outputs/rq2_genre_tests.csv', row.names = FALSE)

# 5. Billboard 200 presence heterogeneity by prior popularity
if (file.exists('data/processed/billboard_events.csv')) {
  cc <- merge(main, load_charts(), by = 'reviewid')
  if (nrow(cc) >= 100 && length(unique(cc$charted_post)) == 2) {
    m <- feols(charted_post ~ score * pop_log + I(score^2) + charted_pre +
               pre_log + pretrend | year + genre_group,
               data = cc, vcov = ~artist_cluster)
    write.csv(coef_table(m, 'RQ2_billboard_popularity'),
              'outputs/rq2_billboard.csv', row.names = FALSE)
  }
}

cat('Saved outputs/rq2_*.csv\n')
