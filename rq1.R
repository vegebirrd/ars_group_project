# Review valence, persistence, decay, and Billboard 200 visibility.
# Primary sample: isolated new releases (is_reissue == 0); older albums
# account for ~80% of scores > 8.5 and none received BNM in this sample.
library(fixest)

script_dir <- dirname(c(sub('^--file=', '', grep('^--file=', commandArgs(FALSE), value = TRUE)), '.')[1])
setwd(normalizePath(script_dir)); source('common.R')
dir.create('outputs', showWarnings = FALSE)

main_all <- analysis_sample()
main_new <- subset(main_all, is_reissue == 0)
main_rei <- subset(main_all, is_reissue == 1)
main_new$abs_short_wins <- winsor(main_new$abs_short)
main_new$abs_long_wins  <- winsor(main_new$abs_long)

cat(sprintf('Score samples | New releases: %d (%d artists) | Reissues: %d | All: %d\n',
            nrow(main_new), length(unique(main_new$artist_cluster)),
            nrow(main_rei), nrow(main_all)))

# 1. Quadratic score models (new releases, artist FE, pooled, placebo)
quad_rows <- list()
for (period in c(PERIOD_ORDER, 'persistence')) {
  y <- paste0('y_', period)
  s_new <- main_new[!is.na(main_new[[y]]), ]
  fit_new <- feols(as.formula(paste(y, '~ score + I(score^2) + pre_log + pretrend | year + genre_group')),
                   data = s_new, vcov = ~artist_cluster)
  quad_rows[[length(quad_rows) + 1]] <- coef_table(
    fit_new, paste0('RQ1_new_', period), list(sample = 'new_releases', outcome = y))

  fit_afe <- feols(as.formula(paste(y, '~ score + I(score^2) + pre_log + pretrend | year + genre_group + artist_cluster')),
                   data = s_new, vcov = ~artist_cluster)
  quad_rows[[length(quad_rows) + 1]] <- coef_table(
    fit_afe, paste0('RQ1_new_artistFE_', period), list(sample = 'new_releases_artist_FE', outcome = y))

  s_all <- main_all[!is.na(main_all[[y]]), ]
  fit_all <- feols(as.formula(paste(y, '~ score + I(score^2) + is_reissue + pre_log + pretrend | year + genre_group')),
                   data = s_all, vcov = ~artist_cluster)
  quad_rows[[length(quad_rows) + 1]] <- coef_table(
    fit_all, paste0('RQ1_all_ctrlReissue_', period), list(sample = 'all_ctrl_reissue', outcome = y))
}

# Pre-review placebo: score should not systematically predict pre-baseline trend.
fit_pl <- feols(pretrend ~ score + I(score^2) + pop_log | year + genre_group,
                data = subset(main_new, !is.na(pop_log)), vcov = ~artist_cluster)
quad_rows[[length(quad_rows) + 1]] <- coef_table(
  fit_pl, 'Pre_review_placebo', list(sample = 'new_releases', outcome = 'pretrend'))

write.csv(do.call(rbind, quad_rows), 'outputs/rq1_quadratic.csv', row.names = FALSE)

# 2. Categorical valence contrasts (relative and absolute views)
valence_fit <- function(y, ref_label = 'Negative (5-7]', dat = main_new, ctrl_reissue = FALSE) {
  keep <- setdiff(VAL_COLS, VAL_COLS[which(VAL_LEVELS == ref_label)])
  ctrls <- c(keep, if (y %in% c('charted_post', 'chart_weeks_post')) 'charted_pre',
             if (ctrl_reissue) 'is_reissue', 'pre_log', 'pretrend')
  f <- as.formula(paste(y, '~', paste(ctrls, collapse = ' + '), '| year + genre_group'))
  feols(f, data = dat[!is.na(dat[[y]]), ], vcov = ~artist_cluster)
}

val_rows <- list()
for (y in c('y_short', 'y_medium', 'y_long', 'y_persistence',
            'abs_short', 'abs_short_wins', 'abs_long', 'abs_long_wins')) {
  for (ref in c('Negative (5-7]', 'Very positive (>8.5)')) {
    if (grepl('^abs_', y) && ref != 'Negative (5-7]') next
    val_rows[[length(val_rows) + 1]] <- coef_table(
      valence_fit(y, ref, dat = main_new),
      paste0('RQ1_val_new_', y),
      list(sample = 'new_releases', outcome = y, reference = ref))
  }
  if (y %in% c('y_short', 'y_long', 'y_persistence')) {
    val_rows[[length(val_rows) + 1]] <- coef_table(
      valence_fit(y, 'Negative (5-7]', dat = main_all, ctrl_reissue = TRUE),
      paste0('RQ1_val_all_', y),
      list(sample = 'all_ctrl_reissue', outcome = y, reference = 'Negative (5-7]'))
  }
}
write.csv(do.call(rbind, val_rows), 'outputs/rq1_valence.csv', row.names = FALSE)

# 3. Post-review decay slope (days 7-55)
pv <- read.csv('data/processed/wiki_daily.csv')
pv <- merge(pv, main_all[, c('reviewid', 'base', 'is_reissue')], by = 'reviewid')
post <- subset(pv, event_day >= 7 & event_day <= 55 & !is.na(views) & !is.na(base))
post$relative <- log1p(post$views) - log1p(post$base)
cnt <- table(post$reviewid)
post <- post[post$reviewid %in% names(cnt)[cnt >= 30], ]
slopes <- do.call(rbind, lapply(split(post, post$reviewid), function(z) {
  cf <- coef(lm(relative ~ event_day, data = z))
  data.frame(reviewid = z$reviewid[1], decay_slope = as.numeric(cf[2]), n_days = nrow(z))
}))
s_all <- merge(main_all[, c('reviewid', VAL_COLS, 'is_reissue', 'pre_log', 'pretrend',
                            'year', 'genre_group', 'artist_cluster')], slopes, by = 'reviewid')
s_new <- subset(s_all, is_reissue == 0)

decay_out <- rbind(
  coef_table(valence_fit('decay_slope', 'Negative (5-7]', dat = s_new),
             'Decay_new_releases', list(sample = 'new_releases')),
  coef_table(valence_fit('decay_slope', 'Negative (5-7]', dat = s_all, ctrl_reissue = TRUE),
             'Decay_all_ctrl_reissue', list(sample = 'all_ctrl_reissue')),
  coef_table(valence_fit('decay_slope', 'Negative (5-7]', dat = s_all),
             'Decay_pooled_naive', list(sample = 'all_naive_confounded'))
)
write.csv(decay_out, 'outputs/rq1_decay.csv', row.names = FALSE)

# 4. New releases vs. reissues summary
rei_summary <- do.call(rbind, lapply(list(new_releases = main_new, reissues = main_rei), function(z) {
  data.frame(
    n_events = nrow(z),
    n_artists = length(unique(z$artist_cluster)),
    mean_score = mean(z$score, na.rm = TRUE),
    share_score_gt_8.5 = mean(z$score > 8.5, na.rm = TRUE),
    share_bnm = mean(z$bnm == 1, na.rm = TRUE),
    mean_pre_log = mean(z$pre_log, na.rm = TRUE),
    mean_pretrend = mean(z$pretrend, na.rm = TRUE),
    mean_y_short = mean(z$y_short, na.rm = TRUE),
    mean_y_medium = mean(z$y_medium, na.rm = TRUE),
    mean_y_long = mean(z$y_long, na.rm = TRUE),
    median_abs_short = median(z$abs_short, na.rm = TRUE)
  )
}))
rei_summary$group <- rownames(rei_summary)
rei_summary <- rei_summary[, c('group', setdiff(names(rei_summary), 'group'))]
write.csv(rei_summary, 'outputs/rq1_reissue_comparison.csv', row.names = FALSE)

# 5. Billboard 200 chart visibility (new releases)
if (file.exists('data/processed/billboard_events.csv')) {
  cc <- merge(main_new, load_charts(), by = 'reviewid')
  if (nrow(cc) >= 100 && length(unique(cc$charted_post)) == 2) {
    m_quad <- feols(charted_post ~ score + I(score^2) + charted_pre + pre_log + pretrend | year + genre_group,
                    data = cc, vcov = ~artist_cluster)
    bb_out <- rbind(
      coef_table(m_quad, 'Billboard_quad_presence', list(outcome = 'charted_post')),
      coef_table(valence_fit('charted_post', 'Negative (5-7]', dat = cc),
                 'Billboard_val_presence', list(outcome = 'charted_post')),
      coef_table(valence_fit('chart_weeks_post', 'Negative (5-7]', dat = cc),
                 'Billboard_val_weeks', list(outcome = 'chart_weeks_post'))
    )
    write.csv(bb_out, 'outputs/rq1_billboard.csv', row.names = FALSE)
  }
}

cat('Saved outputs/rq1_*.csv\n')
