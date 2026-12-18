# Local Best New Music (BNM) estimates via fuzzy RD,
# validity checks (covariate continuity, Frandsen 2017 density test, placebos),
# and PSM comparison.
library(fixest)

script_dir <- dirname(c(sub('^--file=', '', grep('^--file=', commandArgs(FALSE), value = TRUE)), '.')[1])
setwd(normalizePath(script_dir)); source('common.R')
dir.create('outputs/identification', recursive = TRUE, showWarnings = FALSE)

raw <- load_events()
if (file.exists('data/processed/billboard_events.csv')) {
  bb <- load_charts()
  raw <- merge(raw, bb[, c('reviewid', 'charted_pre')], by = 'reviewid', all.x = TRUE)
}

d_all <- analysis_sample(raw)
d_new <- subset(d_all, is_reissue == 0)
d_rei <- subset(d_all, is_reissue == 1)
d_new$abs_short_wins <- winsor(d_new$abs_short)

cat(sprintf('Identification sample | New releases: %d (BNM = %d) | Reissues: %d (BNM = %d)\n',
            nrow(d_new), sum(d_new$bnm), nrow(d_rei), sum(d_rei$bnm)))

save_tbl <- function(x, name) {
  write.csv(x, file.path('outputs/identification', paste0(name, '.csv')), row.names = FALSE)
}

prep_rd <- function(dat, cutoff, bw, kernel = 'triangular') {
  stopifnot(kernel %in% c('triangular', 'uniform'), bw > 0)
  z <- dat[abs(dat$score - cutoff) <= bw + 1e-9, ]
  z$R  <- z$score - cutoff
  z$Z  <- as.integer(z$score >= cutoff - 1e-9)
  z$ZR <- z$Z * z$R
  # Scores are reported in tenths. Include centers within bw and taper
  # to zero another half score bin beyond the stated window.
  z$w  <- if (kernel == 'triangular') 1 - abs(z$R) / (bw + 0.05) else rep(1, nrow(z))
  z
}

# 1. Empirical BNM probability and score density (0.1 increments)
sc_grid <- seq(7.0, 9.5, by = 0.1)
bnm_by_score <- do.call(rbind, lapply(sc_grid, function(s) {
  z_new <- d_new[abs(d_new$score - s) < 0.001, ]
  z_all <- d_all[abs(d_all$score - s) < 0.001, ]
  n_new <- nrow(z_new); k_new <- sum(z_new$bnm)
  p_new <- if (n_new > 0) k_new / n_new else NA_real_
  if (n_new > 0) {
    z95 <- 1.96; den <- 1 + z95^2 / n_new
    cen <- (p_new + z95^2 / (2 * n_new)) / den
    hlf <- (z95 * sqrt((p_new * (1 - p_new) + z95^2 / (4 * n_new)) / n_new)) / den
    lo <- max(0, cen - hlf); hi <- min(1, cen + hlf)
  } else { lo <- NA_real_; hi <- NA_real_ }
  data.frame(
    score = round(s, 1), n_new = n_new, bnm_n = k_new, bnm_rate_new = p_new,
    bnm_ci_lo = lo, bnm_ci_hi = hi,
    mean_y_short_new = if (n_new > 0) mean(z_new$y_short, na.rm = TRUE) else NA_real_,
    n_all = nrow(z_all),
    reissue_share = if (nrow(z_all) > 0) mean(z_all$is_reissue) else NA_real_,
    bnm_rate_all = if (nrow(z_all) > 0) mean(z_all$bnm) else NA_real_
  )
}))
save_tbl(bnm_by_score, 'rd_bnm_by_score')

# 2. Fuzzy RD (local-linear 2SLS with triangular kernel)
run_first_stage <- function(dat, bw, cutoff, kernel = 'triangular', controls = TRUE) {
  z <- prep_rd(dat, cutoff, bw, kernel)
  ctrl_str <- if (controls) ' + pre_log + pretrend' else ''
  fs <- feols(as.formula(paste0('bnm ~ Z + R + ZR', ctrl_str, ' | year + genre_group')),
              data = z, weights = ~w, vcov = ~artist_cluster)
  coef_table(fs, paste0('FS_c', cutoff, '_bw', bw),
             list(cutoff = cutoff, bw = bw, kernel = kernel, controls = controls,
                  stage = 'first_stage', outcome = 'bnm', fs_f = unname(coeftable(fs)['Z', 3]^2)),
             include_r2 = FALSE)
}

run_fuzzy_rd <- function(dat, bw, cutoff = 8.3, kernel = 'triangular', controls = TRUE) {
  z <- prep_rd(dat, cutoff, bw, kernel)
  ctrl_str <- if (controls) ' + pre_log + pretrend' else ''
  meta <- list(cutoff = cutoff, bw = bw, kernel = kernel, controls = controls)
  out <- list(fs = run_first_stage(dat, bw, cutoff, kernel, controls))
  for (y in c(PERIOD_OUTCOMES, 'y_persistence', 'abs_short_wins')) {
    zy <- z[!is.na(z[[y]]), ]
    rf <- feols(as.formula(paste0(y, ' ~ Z + R + ZR', ctrl_str, ' | year + genre_group')),
                data = zy, weights = ~w, vcov = ~artist_cluster)
    iv <- feols(as.formula(paste0(y, ' ~ R + ZR', ctrl_str, ' | year + genre_group | bnm ~ Z')),
                data = zy, weights = ~w, vcov = ~artist_cluster)
    # Draw the actual weighted, covariate-adjusted reduced form. Preserve
    # the score terms and residuals, fixing the other fitted terms at their mean.
    if (cutoff == 8.3 && bw == 0.6 && kernel == 'triangular' && controls && y == 'y_short') {
      zplot <- zy[obs(rf), ]
      beta <- coef(rf)
      signal <- with(zplot, beta['R'] * R + beta['ZR'] * ZR + beta['Z'] * Z)
      anchor <- weighted.mean(zplot$y_short - signal, zplot$w)
      zplot$adjusted <- anchor + signal + resid(rf)
      bins <- do.call(rbind, lapply(split(zplot, zplot$score), function(b) {
        data.frame(R = b$R[1], Y = mean(b$adjusted), n = nrow(b), Z = b$Z[1])
      }))
      lines <- data.frame(R = c(-bw, 0, 0, bw), Z = c(0, 0, 1, 1))
      lines$fit <- with(lines, anchor + beta['R'] * R + beta['ZR'] * Z * R + beta['Z'] * Z)
      save_tbl(bins, 'rd_plot_means')
      save_tbl(lines, 'rd_plot_lines')
    }
    ivf <- as.numeric(fitstat(iv, 'ivwald')$ivwald1$stat)
    out[[paste0('RF_', y)]] <- coef_table(rf, paste0('RF_c', cutoff, '_bw', bw, '_', y),
                                          c(meta, list(stage = 'reduced_form', outcome = y, fs_f = ivf)),
                                          include_r2 = FALSE)
    out[[paste0('IV_', y)]] <- coef_table(iv, paste0('IV_c', cutoff, '_bw', bw, '_', y),
                                          c(meta, list(stage = '2SLS_LATE', outcome = y, fs_f = ivf)),
                                          include_r2 = FALSE)
  }
  do.call(rbind, out)
}

# First-stage diagnostic across candidate cutoffs (8.0 vs. 8.2 vs. 8.3)
fs_grid <- list()
for (cut in c(8.0, 8.2, 8.3)) {
  for (bw in c(0.4, 0.5, 0.6, 0.75, 1.0)) {
    fs_grid[[length(fs_grid) + 1]] <- run_first_stage(d_new, bw, cut)
  }
}
fs_all <- do.call(rbind, fs_grid)
fs_summary <- fs_all[fs_all$term == 'Z', ]
save_tbl(fs_summary, 'rd_first_stage')

# Full 2SLS + reduced form at the empirical cutoff (c = 8.3; plus c = 8.2 check)
rd_grid <- list()
for (cut in c(8.2, 8.3)) {
  for (bw in c(0.4, 0.5, 0.6, 0.75, 1.0)) {
    rd_grid[[length(rd_grid) + 1]] <- run_fuzzy_rd(d_new, bw, cut)
  }
}
rd_grid[[length(rd_grid) + 1]] <- run_fuzzy_rd(d_new, 0.6, 8.3, kernel = 'uniform', controls = TRUE)
rd_grid[[length(rd_grid) + 1]] <- run_fuzzy_rd(d_new, 0.6, 8.3, kernel = 'triangular', controls = FALSE)

rd_table <- do.call(rbind, rd_grid)
save_tbl(rd_table, 'fuzzy_rd_main')

# 3. Fuzzy RD heterogeneity by prior popularity
d_new_pop <- subset(d_new, !is.na(pop_log))
het_rows <- list()
gap_rows <- list()
for (bw in c(0.5, 0.6, 0.75, 1.0)) {
  zb <- prep_rd(d_new_pop, cutoff = 8.3, bw = bw)
  med_p <- median(zb$pop_log)
  for (grp in c('Below median (lesser-known)', 'Above median (established)')) {
    sub <- if (startsWith(grp, 'Below')) zb[zb$pop_log < med_p, ] else zb[zb$pop_log >= med_p, ]
    fs_g <- feols(bnm ~ Z + R + ZR + pre_log + pretrend | year + genre_group,
                  data = sub, weights = ~w, vcov = ~artist_cluster)
    fs_est <- as.numeric(coeftable(fs_g)['Z', 1])
    for (y in c('y_short', 'y_long')) {
      sy <- sub[!is.na(sub[[y]]), ]
      iv_g <- feols(as.formula(paste0(y, ' ~ R + ZR + pre_log + pretrend | year + genre_group | bnm ~ Z')),
                    data = sy, weights = ~w, vcov = ~artist_cluster)
      ivf_g <- as.numeric(fitstat(iv_g, 'ivwald')$ivwald1$stat)
      ct_g <- coef_table(iv_g, paste0('IV_het_bw', bw, '_', y),
                         list(group = grp, bw = bw, outcome = y, med_pop_log = med_p,
                              fs_est = fs_est, fs_f = ivf_g),
                         include_r2 = FALSE)
      het_rows[[length(het_rows) + 1]] <- ct_g[ct_g$term == 'fit_bnm', ]
    }
  }

  # Fully interacted IV reproduces the two split estimates. The coefficient
  # on bnm_low is their difference, with artists clustered across both groups.
  zb$low <- as.integer(zb$pop_log < med_p)
  zb$bnm_low <- zb$low * zb$bnm
  zb$Z_low <- zb$low * zb$Z
  for (y in c('y_short', 'y_long')) {
    f <- as.formula(paste(y, '~ (R + ZR + pre_log + pretrend) + (R + ZR + pre_log + pretrend):low',
                          '| year^low + genre_group^low | bnm + bnm_low ~ Z + Z_low'))
    pooled <- feols(f, data = zb, weights = ~w, vcov = ~artist_cluster)
    gap <- coef_table(pooled, 'below_minus_at_or_above',
                      list(bw = bw, outcome = y, med_pop_log = med_p), include_r2 = FALSE)
    gap_rows[[length(gap_rows) + 1]] <- subset(gap, term == 'fit_bnm_low')
  }
}
gap_tbl <- do.call(rbind, gap_rows)
save_tbl(gap_tbl, 'rd_group_differences')
het_tbl <- do.call(rbind, het_rows)
save_tbl(het_tbl, 'rd_heterogeneity')

# 4. Validity checks: covariate continuity, Frandsen (2017) density test, placebos
# Test for release buzz immediately before the review, outside the baseline.
daily <- read.csv('data/processed/wiki_daily.csv')
# Track a fixed RD window through the week before publication and eight
# subsequent weeks. As in prepare.py, require at least 80% daily coverage.
local_rd <- prep_rd(d_new, 8.3, 0.6)
daily <- subset(daily, reviewid %in% d_all$reviewid & !is.na(views) & event_day >= -7)
daily$week <- daily$event_day %/% 7
weekly <- tapply(daily$views, list(daily$reviewid, daily$week), function(x) {
  if (length(x) >= 6) log1p(mean(x)) else NA_real_
})
weekly_change <- function(d, k) {
  weekly[match(d$reviewid, rownames(weekly)), as.character(k)] - d$pre_log
}
d_new$lead_week <- weekly_change(d_new, -1)
d_all$lead_week <- weekly_change(d_all, -1)
local_rd$lead_week <- weekly_change(local_rd, -1)
weekly_fits <- lapply(-1:7, function(k) {
  local_rd$change <- weekly_change(local_rd, k)
  fit <- feols(change ~ Z + R + ZR + pre_log + pretrend | year + genre_group,
               data = local_rd, weights = ~w, vcov = ~artist_cluster)
  ct <- coef_table(fit, 'weekly_reduced_form',
                   list(first_day = 7 * k, last_day = 7 * k + 6), include_r2 = FALSE)
  subset(ct, term == 'Z')
})
save_tbl(do.call(rbind, weekly_fits), 'rd_weekly')
# Compare the first post-review week directly with the immediately preceding week.
local_rd$week_change <- local_rd$y_short - local_rd$lead_week
diff_fit <- feols(week_change ~ R + ZR + pre_log + pretrend | year + genre_group | bnm ~ Z,
                  data = local_rd, weights = ~w, vcov = ~artist_cluster)
save_tbl(coef_table(diff_fit, 'IV_week_one_vs_prior_week', include_r2 = FALSE), 'rd_week_change')
rm(daily, weekly)
lead_z <- prep_rd(subset(d_new, !is.na(lead_week)), 8.3, 0.6)
lead_fits <- lapply(c('y_short', 'y_long'), function(y) {
  f <- as.formula(paste(y, '~ R + ZR + pre_log + pretrend + lead_week',
                        '| year + genre_group | bnm ~ Z'))
  fit <- feols(f, data = lead_z, weights = ~w, vcov = ~artist_cluster)
  coef_table(fit, 'IV_preweek', list(outcome = y, bw = 0.6, cutoff = 8.3,
             fs_f = as.numeric(fitstat(fit, 'ivwald')$ivwald1$stat)), include_r2 = FALSE)
})
save_tbl(do.call(rbind, lead_fits), 'rd_preweek_adjusted')

# Descriptive fitted index (uses outcome data to estimate the weights).
pred_mod <- lm(y_short ~ pre_log + pop_log + pretrend + year + genre_group,
               data = d_new[!is.na(d_new$pop_log), ])
d_new$predicted_Y <- predict(pred_mod, newdata = d_new)
d_all$predicted_Y <- predict(pred_mod, newdata = d_all)

check_continuity <- function(dat, label, cutoff = 8.3, bw = 0.6) {
  vars <- intersect(c('pre_log', 'pop_log', 'pretrend', 'charted_pre', 'lead_week', 'predicted_Y'), names(dat))
  do.call(rbind, lapply(vars, function(v) {
    z <- prep_rd(dat[!is.na(dat[[v]]), ], cutoff, bw)
    f <- if (v == 'predicted_Y') {
      feols(predicted_Y ~ Z + R + ZR, data = z, weights = ~w, vcov = ~artist_cluster)
    } else if (v == 'lead_week') {
      # Match the pre-publication point in the weekly reduced-form plot.
      feols(lead_week ~ Z + R + ZR + pre_log + pretrend | year + genre_group,
            data = z, weights = ~w, vcov = ~artist_cluster)
    } else {
      feols(as.formula(paste(v, '~ Z + R + ZR | year + genre_group')),
            data = z, weights = ~w, vcov = ~artist_cluster)
    }
    ct <- as.data.frame(coeftable(f))
    data.frame(sample = label, variable = v, estimate = ct['Z', 1], se = ct['Z', 2],
               t = ct['Z', 3], p_value = ct['Z', 4], n_events = nobs(f), row.names = NULL)
  }))
}
cont_tbl <- rbind(
  check_continuity(d_all, 'pooled_with_reissues'),
  check_continuity(d_new, 'new_releases_eligible')
)
save_tbl(cont_tbl, 'rd_covariate_continuity')

# (b) Frandsen (2017) discrete-RV density test (k = 0 linear mass test) at 8.3 vs. round-number 8.0
frandsen_test <- function(scores, c0) {
  n_m1 <- sum(abs(scores - (c0 - 0.1)) < 1e-6)
  n_0  <- sum(abs(scores - c0) < 1e-6)
  n_p1 <- sum(abs(scores - (c0 + 0.1)) < 1e-6)
  bt_tri  <- binom.test(n_0, n_m1 + n_0 + n_p1, p = 1 / 3)
  bt_pair <- binom.test(n_0, n_m1 + n_0, p = 0.5)
  data.frame(
    cutoff = c0, n_below = n_m1, n_at = n_0, n_above = n_p1,
    share_at = n_0 / (n_m1 + n_0 + n_p1),
    frandsen_k0_p = bt_tri$p.value,
    adjacent_pair_p = bt_pair$p.value
  )
}
density_tbl <- do.call(rbind, lapply(c(8.0, 8.2, 8.3, 8.4), function(c0) frandsen_test(d_new$score, c0)))
save_tbl(density_tbl, 'rd_density_test')

# (c) Alternative thresholds (8.0 is heaped and its window includes 8.3)
# and older reviews with no observed BNM at the main threshold.
placebo_rows <- list()
for (cut in c(7.0, 7.5, 7.8, 8.0)) {
  z <- prep_rd(d_new, cut, bw = 0.6)
  fit_y <- feols(y_short ~ Z + R + ZR + pre_log + pretrend | year + genre_group,
                 data = z, weights = ~w, vcov = ~artist_cluster)
  placebo_rows[[length(placebo_rows) + 1]] <- coef_table(
    fit_y, paste0('PLACEBO_new_c', cut),
    list(sample = 'new_releases', cutoff = cut, bw = 0.6, outcome = 'y_short'),
    include_r2 = FALSE)
}
for (bw in c(0.6, 0.8)) {
  z <- prep_rd(d_rei, cutoff = 8.3, bw = bw)
  fit_r <- feols(y_short ~ Z + R + ZR + pre_log + pretrend | year + genre_group,
                 data = z, weights = ~w, vcov = ~artist_cluster)
  placebo_rows[[length(placebo_rows) + 1]] <- coef_table(
    fit_r, paste0('PLACEBO_reissue_c8.3_bw', bw),
    list(sample = 'reissues_ineligible', cutoff = 8.3, bw = bw, outcome = 'y_short'),
    include_r2 = FALSE)
}
placebo_tbl <- do.call(rbind, placebo_rows)
save_tbl(placebo_tbl, 'rd_placebo_cutoffs')

# 5. PSM comparison (all new releases vs. score-overlap window)
run_psm <- function(sub, label, match_on_score = FALSE) {
  sub <- sub[!is.na(sub$pop_log), ]
  f_ps <- if (match_on_score) {
    bnm ~ score + pre_log + pop_log + pretrend + year + genre_group
  } else {
    bnm ~ pre_log + pop_log + pretrend + year + genre_group
  }
  ps_fit <- suppressWarnings(glm(f_ps, data = sub, family = binomial(link = 'logit')))
  sub$pscore <- predict(ps_fit, type = 'response')
  # Deterministic order even when the optional chart join is skipped.
  sub <- sub[order(sub$reviewid), ]
  tr <- sub[sub$bnm == 1, ]; ct <- sub[sub$bnm == 0, ]
  used <- rep(FALSE, nrow(ct)); mt <- character(); mc <- character()
  for (i in seq_len(nrow(tr))) {
    idx <- which(!used); if (!length(idx)) break
    dif <- abs(ct$pscore[idx] - tr$pscore[i])
    j <- idx[which.min(dif)]
    if (min(dif) <= 0.05) { used[j] <- TRUE; mt <- c(mt, tr$reviewid[i]); mc <- c(mc, ct$reviewid[j]) }
  }
  if (!length(mt)) stop('No matched pairs for ', label)
  ms <- sub[match(c(mt, mc), sub$reviewid), ]
  ms$pair <- rep(seq_along(mt), 2)
  smd <- function(x, v) {
    a <- x[x$bnm == 1, v]; b <- x[x$bnm == 0, v]
    (mean(a) - mean(b)) / sqrt((var(a) + var(b)) / 2)
  }
  bal <- do.call(rbind, lapply(c('pre_log', 'pop_log', 'pretrend', 'score'), function(v) {
    data.frame(spec = label, variable = v,
               smd_before = smd(sub, v), smd_after = smd(ms, v),
               abs_before = abs(smd(sub, v)), abs_after = abs(smd(ms, v)))
  }))
  att <- do.call(rbind, lapply(c('y_short', 'y_long', 'y_persistence', 'abs_short_wins'), function(y) {
    # Keep matched pairs intact when a later outcome is missing.
    incomplete <- ms$pair[is.na(ms[[y]])]
    s <- ms[!ms$pair %in% incomplete, ]
    fit <- feols(as.formula(paste(y, '~ bnm + pre_log + pretrend | year + genre_group')),
                 data = s, vcov = ~artist_cluster)
    coef_table(fit, paste0(label, '_', y),
               list(spec = label, outcome = y, n_pairs = nrow(s) / 2,
                    mean_score_bnm = mean(s$score[s$bnm == 1]),
                    mean_score_ctrl = mean(s$score[s$bnm == 0])),
               include_r2 = FALSE)
  }))
  list(bal = bal, att = att)
}

psm_all <- run_psm(d_new, 'PSM_all_new', match_on_score = FALSE)
psm_ovl <- run_psm(subset(d_new, score >= 8.1 & score <= 8.6), 'PSM_score_overlap', match_on_score = TRUE)
save_tbl(rbind(psm_all$bal, psm_ovl$bal), 'psm_balance')
save_tbl(rbind(psm_all$att, psm_ovl$att), 'psm_att')

# Print headline verification summary
main_iv_s <- rd_table[rd_table$model == 'IV_c8.3_bw0.6_y_short' & rd_table$term == 'fit_bnm' &
                      rd_table$kernel == 'triangular' & rd_table$controls == TRUE, ]
main_iv_m <- subset(rd_table, cutoff == 8.3 & bw == .6 & outcome == 'y_medium' &
                    term == 'fit_bnm' & kernel == 'triangular' & controls)
main_iv_l <- rd_table[rd_table$model == 'IV_c8.3_bw0.6_y_long' & rd_table$term == 'fit_bnm' &
                      rd_table$kernel == 'triangular' & rd_table$controls == TRUE, ]
main_fs   <- fs_summary[fs_summary$cutoff == 8.3 & fs_summary$bw == 0.6, ]
rei_pl_z  <- placebo_tbl[placebo_tbl$model == 'PLACEBO_reissue_c8.3_bw0.6' & placebo_tbl$term == 'Z', ]
dens_83   <- density_tbl[density_tbl$cutoff == 8.3, ]

cat(sprintf('Headline Fuzzy RD (c=8.3, bw=0.6, new releases, n=%d):\n', main_iv_s$n_events))
cat(sprintf('  First stage:      %+.3f (SE=%.3f, clustered Wald F=%.1f)\n', main_fs$estimate, main_fs$se, main_iv_s$fs_f))
cat(sprintf('  Week 1 LATE:      %+.3f (SE=%.3f, p=%.4f)\n', main_iv_s$estimate, main_iv_s$se, main_iv_s$p_value))
cat(sprintf('  Weeks 2-4 LATE:   %+.3f (SE=%.3f, p=%.4f)\n', main_iv_m$estimate, main_iv_m$se, main_iv_m$p_value))
cat(sprintf('  Weeks 5-8 LATE:    %+.3f (SE=%.3f, p=%.4f)\n', main_iv_l$estimate, main_iv_l$se, main_iv_l$p_value))
het_lo_s <- het_tbl[het_tbl$bw == 0.6 & startsWith(het_tbl$group, 'Below') & het_tbl$outcome == 'y_short', ]
het_lo_l <- het_tbl[het_tbl$bw == 0.6 & startsWith(het_tbl$group, 'Below') & het_tbl$outcome == 'y_long', ]
het_hi_s <- het_tbl[het_tbl$bw == 0.6 & startsWith(het_tbl$group, 'Above') & het_tbl$outcome == 'y_short', ]
het_hi_l <- het_tbl[het_tbl$bw == 0.6 & startsWith(het_tbl$group, 'Above') & het_tbl$outcome == 'y_long', ]
cat(sprintf('  Low-pop LATE:     week 1 %+.3f (p=%.4f), weeks 5-8 %+.3f (p=%.4f), F=%.1f (n=%d)\n',
            het_lo_s$estimate, het_lo_s$p_value, het_lo_l$estimate, het_lo_l$p_value, het_lo_s$fs_f, het_lo_s$n_events))
cat(sprintf('  High-pop LATE:    week 1 %+.3f (p=%.4f), weeks 5-8 %+.3f (p=%.4f), F=%.1f (n=%d)\n',
            het_hi_s$estimate, het_hi_s$p_value, het_hi_l$estimate, het_hi_l$p_value, het_hi_s$fs_f, het_hi_s$n_events))
cat(sprintf('  Density (8.3):    n=(%d, %d, %d), Frandsen k=0 p=%.3f\n',
            dens_83$n_below, dens_83$n_at, dens_83$n_above, dens_83$frandsen_k0_p))
cat(sprintf('  Reissue placebo:  %+.3f (SE=%.3f, p=%.3f, n=%d)\n',
            rei_pl_z$estimate, rei_pl_z$se, rei_pl_z$p_value, rei_pl_z$n_events))
print(subset(gap_tbl, bw == 0.6, select = c(outcome, estimate, se, p_value)))
cat('Saved outputs/identification/*.csv\n')
