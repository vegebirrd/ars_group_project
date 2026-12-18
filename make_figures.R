# Generate figures in outputs/figures/ and outputs/identification/.
# Run after rq1.R, rq2.R, and identification.R: Rscript make_figures.R
library(fixest)
library(ggplot2)

script_dir <- dirname(c(sub('^--file=', '', grep('^--file=', commandArgs(FALSE), value = TRUE)), '.')[1])
setwd(normalizePath(script_dir)); source('common.R')

FIG_DIR <- 'outputs/figures'
ID_DIR  <- 'outputs/identification'
dir.create(FIG_DIR, recursive = TRUE, showWarnings = FALSE)
dir.create(ID_DIR,  recursive = TRUE, showWarnings = FALSE)

DARK_RED <- '#820010'
CRIMSON  <- '#b8323e'
AMBER    <- '#cc7a22'
SKY      <- '#4d82b5'
NAVY     <- '#1b3f66'
GREY     <- '#5f6670'
VAL_PALETTE <- c(CRIMSON, AMBER, SKY, NAVY)

fmt_n <- function(x) format(as.integer(x), big.mark = ',', trim = TRUE)
fmt_p <- function(p) ifelse(p < 0.001, 'p < 0.001', sprintf('p = %.3f', p))

THEME <- theme_minimal(base_size = 14.5) + theme(
  plot.title        = element_text(face = 'bold', hjust = 0, size = 15.5, colour = '#111827',
                                   margin = margin(b = 3)),
  plot.subtitle     = element_text(size = 11.8, colour = '#4b5563', margin = margin(b = 8)),
  legend.position   = 'bottom',
  legend.title      = element_blank(),
  legend.text       = element_text(size = 11.6, colour = '#1f2937'),
  legend.margin     = margin(t = -2, b = 0),
  legend.key.width  = unit(1.3, 'lines'),
  panel.grid.minor  = element_blank(),
  panel.grid.major  = element_line(colour = '#e5e7eb', linewidth = 0.45),
  strip.text        = element_text(face = 'bold', size = 12.6, colour = '#1f2937'),
  axis.title        = element_text(size = 12.6, colour = '#1f2937'),
  axis.text         = element_text(size = 11.6, colour = '#374151'),
  plot.background   = element_rect(fill = 'white', colour = NA),
  plot.margin       = margin(6, 10, 6, 6)
)

save_fig <- function(p, name, w = 8.0, h = 4.6, dir = FIG_DIR) {
  ggsave(file.path(dir, paste0(name, '.pdf')), p, width = w, height = h, device = 'pdf')
  ggsave(file.path(dir, paste0(name, '.png')), p, width = w, height = h, dpi = 300, device = 'png')
  cat('saved', file.path(dir, name), '\n')
}

# Load standardized panel and construct samples
main_all <- analysis_sample()
main_new <- subset(main_all, is_reissue == 0)
main_rei <- subset(main_all, is_reissue == 1)
with_prior <- subset(main_new, !is.na(pop_log))
s0 <- median(main_new$score, na.rm = TRUE)
n_new <- nrow(main_new)
n_rei <- nrow(main_rei)
n_prior <- nrow(with_prior)

# 1. Event study: new releases by valence vs. reissues
pv <- read.csv('data/processed/wiki_daily.csv')
pv <- merge(pv, main_all[, c('reviewid', 'valence', 'base', 'is_reissue', 'artist_cluster')], by = 'reviewid')
pv <- subset(pv, !is.na(views) & !is.na(base) & event_day >= -42 & event_day <= 55)
pv$relative <- log1p(pv$views) - log1p(pv$base)

panel_a_lab <- sprintf('A. New releases by valence (n = %s)', fmt_n(n_new))
rei_lab     <- sprintf('Older albums (n = %s)', fmt_n(n_rei))

pv_new <- subset(pv, is_reissue == 0)
es_val <- do.call(rbind, lapply(split(pv_new, list(pv_new$event_day, pv_new$valence), drop = TRUE), function(z) {
  data.frame(event_day = z$event_day[1], series = as.character(z$valence[1]),
             est = mean(z$relative), se = mean_se(z$relative, z$artist_cluster),
             panel = panel_a_lab)
}))

pv$grp_rei <- ifelse(pv$is_reissue == 1, rei_lab, 'All new releases')
es_rei <- do.call(rbind, lapply(split(pv, list(pv$event_day, pv$grp_rei), drop = TRUE), function(z) {
  data.frame(event_day = z$event_day[1], series = z$grp_rei[1],
             est = mean(z$relative), se = mean_se(z$relative, z$artist_cluster),
             panel = 'B. New releases and older albums')
}))

es_all <- rbind(es_val, es_rei)
es_all$lo <- es_all$est - 1.96 * es_all$se
es_all$hi <- es_all$est + 1.96 * es_all$se
es_all$series <- factor(es_all$series, levels = c(VAL_LEVELS, 'All new releases', rei_lab))
ES_COLS <- c(setNames(VAL_PALETTE, VAL_LEVELS),
             'All new releases' = '#6b7280',
             setNames(DARK_RED, rei_lab))

p_es <- ggplot(es_all, aes(event_day, est, colour = series, fill = series)) +
  annotate('rect', xmin = -28, xmax = -8, ymin = -Inf, ymax = Inf, fill = GREY, alpha = 0.09) +
  geom_vline(xintercept = 0, linetype = 'dashed', colour = GREY, linewidth = 0.65) +
  geom_ribbon(aes(ymin = lo, ymax = hi), alpha = 0.13, colour = NA) +
  geom_line(linewidth = 0.95) +
  facet_wrap(~panel, ncol = 2) +
  scale_colour_manual(values = ES_COLS) +
  scale_fill_manual(values = ES_COLS) +
  guides(colour = guide_legend(nrow = 2), fill = guide_legend(nrow = 2)) +
  labs(title = 'Daily Wikipedia attention around Pitchfork reviews',
       subtitle = 'Shaded = baseline [-28,-8]; dashed = review day 0. Older albums peak on day 0.',
       x = 'Days relative to review publication',
       y = 'log(1 + views) - log(1 + baseline)') + THEME
save_fig(p_es, 'event_study', w = 9.0, h = 4.35)

# 2. Valence effects forest plot (new releases)
vc <- read.csv('outputs/rq1_valence.csv')
vc <- vc[vc$sample == 'new_releases' & vc$reference == 'Negative (5-7]' &
         vc$term %in% c('v1', 'v3', 'v4') &
         vc$outcome %in% PERIOD_OUTCOMES, ]
vc$group <- factor(vc$term, levels = c('v1', 'v3', 'v4'),
                   labels = c('Very neg.\n(<= 5)', 'Positive\n(7-8.5]', 'Very pos.\n(> 8.5)'))
vc$period <- factor(sub('^y_', '', vc$outcome), levels = PERIOD_ORDER, labels = PERIOD_LAB[PERIOD_ORDER])
vc$lo <- vc$estimate - 1.96 * vc$se
vc$hi <- vc$estimate + 1.96 * vc$se

p_val <- ggplot(vc, aes(estimate, group, colour = group)) +
  geom_vline(xintercept = 0, linetype = 'dashed', colour = GREY) +
  geom_errorbar(aes(xmin = lo, xmax = hi), width = 0.18, linewidth = 0.95) +
  geom_point(size = 3.2) +
  facet_wrap(~period, ncol = 3) +
  scale_colour_manual(values = c(CRIMSON, SKY, DARK_RED)) +
  labs(title = 'Attention lift by review valence (new releases)',
       subtitle = sprintf('vs. Negative (5-7]; year & genre FEs, artist-clustered 95%% CIs (n = %s).', fmt_n(n_new)),
       x = 'Log attention change vs. Negative (5-7]', y = NULL) +
  THEME + theme(legend.position = 'none', panel.spacing.x = unit(1.0, 'lines'))
save_fig(p_val, 'valence_effects', w = 8.4, h = 3.9)

# 3. Score-attention curve (quadratic fit, new releases)
fits_u <- setNames(lapply(PERIOD_ORDER, function(pp) {
  y <- paste0('y_', pp)
  s <- main_new[!is.na(main_new[[y]]), ]
  s$sc_c <- s$score - s0
  feols(as.formula(paste(y, '~ sc_c + I(sc_c^2) + pre_log + pretrend | year + genre_group')),
        data = s, vcov = ~artist_cluster)
}), PERIOD_ORDER)

sc_seq <- seq(2.0, 9.5, by = 0.1)
u_df <- do.call(rbind, lapply(PERIOD_ORDER, function(pp) {
  f <- fits_u[[pp]]
  z <- do.call(rbind, lapply(sc_seq - s0, function(q) combo(f, c(sc_c = q, `I(I(sc_c^2))` = q^2))))
  z$score <- sc_seq; z$period <- pp; z
}))
u_df$period <- factor(u_df$period, levels = PERIOD_ORDER, labels = PERIOD_LAB[PERIOD_ORDER])

p_u <- ggplot(u_df, aes(score, est)) +
  geom_hline(yintercept = 0, linetype = 'dashed', colour = GREY) +
  geom_vline(xintercept = s0, linetype = 'dotted', colour = GREY) +
  geom_ribbon(aes(ymin = lo, ymax = hi), fill = SKY, alpha = 0.22) +
  geom_line(colour = NAVY, linewidth = 1.1) +
  facet_wrap(~period, ncol = 3) +
  labs(title = 'Nonlinear score-attention curve (new releases)',
       subtitle = paste0('Relative to median score (', round(s0, 1), '); asymmetric J-shaped acclaim surge.'),
       x = 'Pitchfork score', y = 'Difference vs. median score (log pts)') + THEME
save_fig(p_u, 'u_shape', w = 8.6, h = 3.9)

# 4. Post-review decay slope (new releases vs. pooled)
dc <- read.csv('outputs/rq1_decay.csv')
dc <- dc[dc$term %in% c('v1', 'v3', 'v4') & dc$sample %in% c('new_releases', 'all_naive_confounded'), ]
dc$group <- factor(dc$term, levels = c('v1', 'v3', 'v4'),
                   labels = c('Very neg. (<= 5)', 'Positive (7-8.5]', 'Very pos. (> 8.5)'))
dc$sample <- factor(dc$sample, levels = c('new_releases', 'all_naive_confounded'),
                    labels = c('New releases only', 'Pooled with reissues'))
dc$lo <- dc$estimate - 1.96 * dc$se
dc$hi <- dc$estimate + 1.96 * dc$se

p_dc <- ggplot(dc, aes(estimate, group, colour = sample)) +
  geom_vline(xintercept = 0, linetype = 'dashed', colour = GREY) +
  geom_errorbar(aes(xmin = lo, xmax = hi), position = position_dodge(0.35), width = 0.16, linewidth = 0.9) +
  geom_point(position = position_dodge(0.35), size = 3.0) +
  scale_colour_manual(values = c('New releases only' = DARK_RED,
                                 'Pooled with reissues' = GREY)) +
  labs(title = 'Post-review attention decay slope (days 7-55)',
       subtitle = 'vs. Negative (5-7]; pooling reissues flips the > 8.5 decay sign.',
       x = 'Daily decay slope difference (log pts / day)', y = NULL) + THEME
save_fig(p_dc, 'attention_decay', w = 8.0, h = 4.0)

# 5. Marginal effect of score and valence by prior popularity
fit_pop <- feols(y_short ~ score * pop_log + I(score^2) + pre_log + pretrend | year + genre_group,
                 data = with_prior[!is.na(with_prior$y_short), ], vcov = ~artist_cluster)
pop_ct <- coeftable(fit_pop)
inter_est <- pop_ct['score:pop_log', 1]
inter_p   <- pop_ct['score:pop_log', 4]
pop_seq <- seq(quantile(with_prior$pop_log, 0.05), quantile(with_prior$pop_log, 0.95), length.out = 100)
me_pop <- do.call(rbind, lapply(pop_seq, function(p) {
  z <- combo(fit_pop, c(score = 1, `I(I(score^2))` = 2 * s0, `score:pop_log` = p))
  z$pop_log <- p; z
}))

p_sp <- ggplot(me_pop, aes(pop_log, est)) +
  geom_hline(yintercept = 0, linetype = 'dashed', colour = GREY) +
  geom_vline(xintercept = median(with_prior$pop_log), linetype = 'dotted', colour = GREY) +
  geom_ribbon(aes(ymin = lo, ymax = hi), fill = DARK_RED, alpha = 0.16) +
  geom_line(colour = DARK_RED, linewidth = 1.2) +
  labs(title = 'Score gradient declines with prior popularity',
       subtitle = sprintf('+1 score point at median (%.1f); score x pop = %.3f (%s, n = %s).',
                          s0, inter_est, fmt_p(inter_p), fmt_n(n_prior)),
       x = 'Prior popularity: log(1 + mean views [-180, -61])',
       y = 'Marginal effect (week 1 log points)') + THEME
save_fig(p_sp, 'score_by_popularity', w = 7.6, h = 4.3)

fit_vp <- feols(y_short ~ v1 + v3 + v4 + pop_log + v1:pop_log + v3:pop_log + v4:pop_log +
                pre_log + pretrend | year + genre_group,
                data = with_prior[!is.na(with_prior$y_short), ], vcov = ~artist_cluster)
pp_seq <- seq(quantile(with_prior$pop_log, .05), quantile(with_prior$pop_log, .95), length.out = 100)
grps <- c('v1', 'v3', 'v4')
glab <- c('Very neg. (<= 5)', 'Positive (7-8.5]', 'Very pos. (> 8.5)')
vp_df <- do.call(rbind, lapply(seq_along(grps), function(i) {
  g <- grps[i]; it <- paste0(g, ':pop_log')
  z <- do.call(rbind, lapply(pp_seq, function(q) combo(fit_vp, setNames(c(1, q), c(g, it)))))
  z$pop_log <- pp_seq; z$group <- glab[i]; z
}))
vp_df$group <- factor(vp_df$group, levels = glab)

p_vp <- ggplot(vp_df, aes(pop_log, est, colour = group, fill = group)) +
  geom_hline(yintercept = 0, linetype = 'dashed', colour = GREY) +
  geom_ribbon(aes(ymin = lo, ymax = hi), alpha = 0.14, colour = NA) +
  geom_line(linewidth = 1.15) +
  scale_colour_manual(values = c(CRIMSON, SKY, NAVY)) +
  scale_fill_manual(values = c(CRIMSON, SKY, NAVY)) +
  labs(title = 'Valence premium across prior popularity',
       subtitle = 'Adjusted score-band differences relative to (5, 7].',
       x = 'Prior popularity: log(1 + mean views [-180, -61])',
       y = 'Week 1 log change') + THEME
save_fig(p_vp, 'valence_by_popularity', w = 7.4, h = 4.35)

# 6. Popularity quartiles (relative vs. absolute gains)
q <- read.csv('outputs/rq2_popularity_quartiles.csv')
q$label <- factor(q$pop_quartile, levels = 1:4, labels = c('Q1\n(least known)', 'Q2', 'Q3', 'Q4\n(most known)'))
dq <- rbind(
  data.frame(quartile = q$label, value = q$growth_pct_median,
             txt = sprintf('%.0f%%', q$growth_pct_median), measure = 'Median growth'),
  data.frame(quartile = q$label, value = q$abs_short_median,
             txt = format(round(q$abs_short_median), big.mark = ',', trim = TRUE),
             measure = 'Median gain / day')
)
dq$measure <- factor(dq$measure, levels = c('Median growth', 'Median gain / day'))

p_q <- ggplot(dq, aes(quartile, value, fill = quartile)) +
  geom_col(width = 0.62, alpha = 0.92) +
  geom_text(aes(label = txt), vjust = -0.35, size = 4.0, fontface = 'bold', colour = '#111827') +
  facet_wrap(~measure, scales = 'free_y') +
  scale_y_continuous(expand = expansion(mult = c(0, 0.18))) +
  scale_fill_manual(values = c(DARK_RED, '#b85c66', SKY, NAVY)) +
  labs(title = 'Median growth and extra visits by popularity',
       subtitle = sprintf('Within-year prior popularity quartiles (new releases, n = %s).', fmt_n(n_prior)),
       x = NULL, y = NULL) + THEME + theme(legend.position = 'none')
save_fig(p_q, 'popularity_quartiles', w = 7.4, h = 4.0)

# 7. Genre heterogeneity
fit_genre <- feols(y_short ~ score * genre_group + I(score^2) + pop_log + pre_log + pretrend | year,
                   data = with_prior[!is.na(with_prior$y_short), ], vcov = ~artist_cluster)
base_g <- levels(with_prior$genre_group)[1]
other_g <- setdiff(levels(with_prior$genre_group), base_g)
g_rows <- lapply(other_g, function(g) {
  w <- c(score = 1, `I(I(score^2))` = 2 * s0)
  wt <- paste0('score:genre_group', g)
  if (wt %in% names(coef(fit_genre))) w[wt] <- 1
  z <- combo(fit_genre, w)
  data.frame(genre = g, est = z$est, se = z$se, lo = z$lo, hi = z$hi)
})
z0 <- combo(fit_genre, c(score = 1, `I(I(score^2))` = 2 * s0))
g_rows[[length(g_rows) + 1]] <- data.frame(genre = base_g, est = z0$est, se = z0$se, lo = z0$lo, hi = z0$hi)
gd <- do.call(rbind, g_rows)
gd <- gd[order(gd$est), ]; gd$genre <- factor(gd$genre, levels = gd$genre)
gtests <- read.csv('outputs/rq2_genre_tests.csv')
p_joint <- subset(gtests, band == 'score' & scope == 'all')$p_value
stopifnot(length(p_joint) == 1L)
p_g <- ggplot(gd, aes(est, genre)) +
  geom_vline(xintercept = 0, linetype = 'dashed', colour = GREY) +
  geom_errorbar(aes(xmin = lo, xmax = hi), width = 0.18, linewidth = 0.9, colour = NAVY) +
  geom_point(size = 3.0, colour = NAVY) +
  labs(title = 'Week 1 score slopes by genre',
       subtitle = sprintf('At score %.1f, joint test of equal slopes p = %.3f. Artist-clustered 95%% intervals.', s0, p_joint),
       x = 'Slope at the median score (log points per score point)', y = NULL) + THEME
save_fig(p_g, 'score_by_genre', w = 7.8, h = 4.3)

# 8. Identification: First-stage P(BNM = 1 | score)
rd_all <- read.csv(file.path(ID_DIR, 'fuzzy_rd_main.csv'))

bs <- read.csv(file.path(ID_DIR, 'rd_bnm_by_score.csv'))
bs_plot <- subset(bs, score >= 7.5 & score <= 9.0)
fs_lab <- sprintf('%.1f%% to %.1f%%', 100 * bs$bnm_rate_new[bs$score == 8.2],
                         100 * bs$bnm_rate_new[bs$score == 8.3])

bs_long <- rbind(
  data.frame(score = bs_plot$score, prob = bs_plot$bnm_rate_new,
             lo = bs_plot$bnm_ci_lo, hi = bs_plot$bnm_ci_hi,
             series = 'New releases'),
  data.frame(score = bs_plot$score, prob = bs_plot$bnm_rate_all,
             lo = NA_real_, hi = NA_real_,
             series = 'Including older albums')
)
bs_long$series <- factor(bs_long$series,
                         levels = c('New releases', 'Including older albums'))

p_bnm <- ggplot(bs_long, aes(score, prob, colour = series)) +
  geom_vline(xintercept = 8.0, linetype = 'dashed', colour = '#9ca3af', linewidth = 0.6) +
  geom_vline(xintercept = 8.3, linetype = 'dashed', colour = DARK_RED, linewidth = 0.85) +
  geom_errorbar(aes(ymin = lo, ymax = hi), width = 0.025, linewidth = 0.75, na.rm = TRUE) +
  geom_line(linewidth = 1.15) +
  geom_point(size = 2.8) +
  annotate('text', x = 7.98, y = 0.90, label = '8.0\n0% BNM', hjust = 1, size = 3.8, colour = GREY) +
  annotate('text', x = 8.36, y = 0.10, label = fs_lab,
           hjust = 0, size = 4.0, fontface = 'bold', colour = DARK_RED) +
  scale_colour_manual(values = c('New releases' = DARK_RED,
                                 'Including older albums' = '#9ca3af')) +
  scale_y_continuous(limits = c(0, 1.04), labels = function(x) paste0(round(100 * x), '%')) +
  scale_x_continuous(breaks = c(7.5, 7.8, 8.0, 8.3, 8.6, 9.0)) +
  labs(title = 'BNM probability by score',
       subtitle = '95% Wilson CIs; reissues (0% BNM) dilute high-score rates.',
       x = 'Pitchfork score', y = 'P(Best New Music = 1)') + THEME
save_fig(p_bnm, 'fig_bnm_probability', w = 6.2, h = 4.4, dir = ID_DIR)

# 9. Identification: Discrete RD plot at c = 8.3
cutoff <- 8.3
bmean <- read.csv(file.path(ID_DIR, 'rd_plot_means.csv'))
fit_side <- read.csv(file.path(ID_DIR, 'rd_plot_lines.csv'))
bmean$side <- factor(bmean$Z, 0:1, c('Below 8.3', 'At / above 8.3'))
fit_side$side <- factor(fit_side$Z, 0:1, c('Below 8.3', 'At / above 8.3'))
rf <- subset(rd_all, cutoff == 8.3 & bw == 0.6 & kernel == 'triangular' & controls &
             stage == 'reduced_form' & term == 'Z' & outcome == 'y_short')
stopifnot(nrow(rf) == 1, abs(diff(fit_side$fit[2:3]) - rf$estimate) < 1e-8)
rf_lab <- sprintf('Jump = %+.3f\n(SE %.3f)', rf$estimate, rf$se)

p_rd <- ggplot() +
  geom_vline(xintercept = 0, linetype = 'dashed', colour = DARK_RED, linewidth = 0.85) +
  geom_line(data = fit_side, aes(R, fit, colour = side), linewidth = 1.2) +
  geom_point(data = bmean, aes(R, Y, colour = side, size = n), shape = 16) +
  annotate('label', x = 0.04, y = 0.68, label = rf_lab,
           hjust = 0, size = 3.5, fontface = 'bold', colour = DARK_RED,
           fill = '#fdf2f3', linewidth = 0.35) +
  scale_colour_manual(values = c('Below 8.3' = NAVY, 'At / above 8.3' = DARK_RED)) +
  scale_size_continuous(range = c(2.5, 5.5), guide = 'none') +
  scale_x_continuous(breaks = seq(-0.6, 0.6, by = 0.2),
                     labels = function(x) sprintf('%.1f', cutoff + x)) +
  labs(title = 'Reduced-Form RD at score = 8.3',
       subtitle = '0.1-score bin means (sized by n) + triangular local-linear fit.',
       x = 'Pitchfork score (cutoff c = 8.3)',
       y = 'Adjusted week 1 growth (log points)') + THEME
save_fig(p_rd, 'fig_rd_graph', w = 6.2, h = 4.4, dir = ID_DIR)

# 10. Identification: Bandwidth stability, first stage, and covariate continuity
iv_bw <- subset(rd_all, cutoff == 8.3 & stage == '2SLS_LATE' & term == 'fit_bnm' &
                kernel == 'triangular' & controls == TRUE & outcome %in% c('y_short', 'y_long'))
iv_bw$horizon <- factor(iv_bw$outcome, levels = c('y_short', 'y_long'),
                        labels = ENDPOINT_LAB)
iv_bw$lo <- iv_bw$estimate - 1.96 * iv_bw$se
iv_bw$hi <- iv_bw$estimate + 1.96 * iv_bw$se

p_bw <- ggplot(iv_bw, aes(factor(bw), estimate, colour = horizon, group = horizon)) +
  geom_hline(yintercept = 0, linetype = 'dashed', colour = GREY) +
  geom_errorbar(aes(ymin = lo, ymax = hi), position = position_dodge(0.25), width = 0.14, linewidth = 0.9) +
  geom_line(position = position_dodge(0.25), linewidth = 1.0) +
  geom_point(position = position_dodge(0.25), size = 3.0) +
  scale_colour_manual(values = setNames(c(DARK_RED, NAVY), ENDPOINT_LAB)) +
  labs(title = 'Fuzzy RD LATE across bandwidths (c = 8.3)',
       subtitle = 'Local linear IV estimates with artist-clustered 95% intervals.',
       x = 'Bandwidth around 8.3', y = '2SLS LATE (log pts, 95% CI)') + THEME
save_fig(p_bw, 'fig_rd_late', w = 7.6, h = 4.2, dir = ID_DIR)

fs_tbl <- read.csv(file.path(ID_DIR, 'rd_first_stage.csv'))
fs_tbl$cut_lab <- factor(fs_tbl$cutoff, levels = c(8, 8.2, 8.3),
                         labels = c('c = 8.0', 'c = 8.2', 'c = 8.3'))
p_fs <- ggplot(fs_tbl, aes(factor(bw), estimate, colour = cut_lab, group = cut_lab)) +
  geom_hline(yintercept = 0, linetype = 'dashed', colour = GREY) +
  geom_errorbar(aes(ymin = estimate - 1.96 * se, ymax = estimate + 1.96 * se), width = 0.12, linewidth = 0.85) +
  geom_line(linewidth = 1.0) + geom_point(size = 2.8) +
  scale_colour_manual(values = c('c = 8.0' = GREY, 'c = 8.2' = AMBER, 'c = 8.3' = DARK_RED)) +
  labs(title = 'First-stage BNM jump across candidate cutoffs',
       subtitle = 'The largest fitted jump among these candidates occurs at 8.3.',
       x = 'Bandwidth', y = 'Jump in P(BNM = 1) at cutoff') + THEME
save_fig(p_fs, 'fig_rd_first_stage', w = 7.6, h = 4.2, dir = ID_DIR)

cc_tbl <- read.csv(file.path(ID_DIR, 'rd_covariate_continuity.csv'))
cc_tbl <- subset(cc_tbl, variable %in% c('pre_log', 'pop_log', 'pretrend', 'lead_week'))
p_new_pop <- cc_tbl$p_value[cc_tbl$sample == 'new_releases_eligible' & cc_tbl$variable == 'pop_log']
p_pool_pop <- cc_tbl$p_value[cc_tbl$sample == 'pooled_with_reissues' & cc_tbl$variable == 'pop_log'][1]
elig_lab <- sprintf('New releases (prior popularity p = %.2f)', p_new_pop)
pool_lab <- sprintf('All reviews (prior popularity p = %.3f)', p_pool_pop)

cc_tbl$var_lab <- factor(cc_tbl$variable,
                         levels = c('lead_week', 'pretrend', 'pop_log', 'pre_log'),
                         labels = c('Prior week\n[-7,-1]', 'Pre-trend\n[-56,-29]',
                                    'Prior pop.\n[-180,-61]', 'Baseline\n[-28,-8]'))
cc_tbl$samp_lab <- factor(cc_tbl$sample, levels = c('new_releases_eligible', 'pooled_with_reissues'),
                          labels = c(elig_lab, pool_lab))
cc_tbl$lo <- cc_tbl$estimate - 1.96 * cc_tbl$se
cc_tbl$hi <- cc_tbl$estimate + 1.96 * cc_tbl$se

p_cont <- ggplot(cc_tbl, aes(estimate, var_lab, colour = samp_lab)) +
  geom_vline(xintercept = 0, linetype = 'dashed', colour = GREY) +
  geom_errorbar(aes(xmin = lo, xmax = hi), position = position_dodge(0.35), width = 0.18, linewidth = 0.9) +
  geom_point(position = position_dodge(0.35), size = 3.0) +
  scale_colour_manual(values = setNames(c(NAVY, CRIMSON), c(elig_lab, pool_lab))) +
  guides(colour = guide_legend(nrow = 2)) +
  labs(title = 'RD Validity: Predetermined covariate continuity at 8.3',
       subtitle = 'Prior popularity shows a smaller gap in the new-release sample.',
       x = 'Estimated discontinuity at 8.3 (95% CI)', y = NULL) + THEME
save_fig(p_cont, 'fig_rd_continuity', w = 7.8, h = 4.1, dir = ID_DIR)

# 11. Identification: Fuzzy RD LATE vs. PSM ATT comparison
psm <- read.csv(file.path(ID_DIR, 'psm_att.csv'))
psm_sub <- subset(psm, term == 'bnm' & outcome %in% c('y_short', 'y_long'))
psm_sub$method <- ifelse(psm_sub$spec == 'PSM_all_new',
                         'Naive PSM (all new)',
                         'Score-overlap PSM [8.1, 8.6]')
rd_sub <- subset(rd_all, cutoff == 8.3 & bw == 0.6 & kernel == 'triangular' & controls == TRUE &
                 stage == '2SLS_LATE' & term == 'fit_bnm' & outcome %in% c('y_short', 'y_long'))
rd_sub$method <- 'Fuzzy RD 2SLS LATE (c = 8.3)'

cmp <- rbind(
  data.frame(outcome = rd_sub$outcome, est = rd_sub$estimate, se = rd_sub$se, method = rd_sub$method),
  data.frame(outcome = psm_sub$outcome, est = psm_sub$estimate, se = psm_sub$se, method = psm_sub$method)
)
cmp$outcome <- factor(cmp$outcome, levels = c('y_short', 'y_long'),
                      labels = ENDPOINT_LAB)
cmp$method <- factor(cmp$method, levels = c(
  'Fuzzy RD 2SLS LATE (c = 8.3)',
  'Score-overlap PSM [8.1, 8.6]',
  'Naive PSM (all new)'
))
cmp$lo <- cmp$est - 1.96 * cmp$se
cmp$hi <- cmp$est + 1.96 * cmp$se

p_cmp <- ggplot(cmp, aes(outcome, est, colour = method)) +
  geom_hline(yintercept = 0, linetype = 'dashed', colour = GREY) +
  geom_errorbar(aes(ymin = lo, ymax = hi), position = position_dodge(0.38), width = 0.14, linewidth = 0.95) +
  geom_point(position = position_dodge(0.38), size = 3.2) +
  scale_colour_manual(values = c(DARK_RED, AMBER, NAVY)) +
  guides(colour = guide_legend(nrow = 3)) +
  labs(title = 'Fuzzy RD vs. PSM estimates',
       subtitle = 'Matching and local IV use different samples and target different contrasts.',
       x = NULL, y = 'Estimated BNM effect (log pts, 95% CI)') + THEME
save_fig(p_cmp, 'fig_psm_vs_rd', w = 7.4, h = 4.6, dir = ID_DIR)

# 12. Identification: Fuzzy RD heterogeneity by prior popularity
het <- read.csv(file.path(ID_DIR, 'rd_heterogeneity.csv'))
het6 <- subset(het, bw == 0.6 & outcome %in% c('y_short', 'y_long'))
n_rd_pool <- rd_sub$n_events[rd_sub$outcome == 'y_short'][1]
n_rd_low  <- het6$n_events[startsWith(het6$group, 'Below') & het6$outcome == 'y_short'][1]
n_rd_high <- het6$n_events[startsWith(het6$group, 'Above') & het6$outcome == 'y_short'][1]
lab_pool  <- sprintf('Pooled\n(n = %s)', fmt_n(n_rd_pool))
lab_low   <- sprintf('Lesser-known\n(n = %s)', fmt_n(n_rd_low))
lab_high  <- sprintf('Established\n(n = %s)', fmt_n(n_rd_high))

het_df <- rbind(
  data.frame(group = lab_pool, outcome = rd_sub$outcome,
             est = rd_sub$estimate, se = rd_sub$se),
  data.frame(group = ifelse(startsWith(het6$group, 'Below'), lab_low, lab_high),
             outcome = het6$outcome, est = het6$estimate, se = het6$se)
)
het_df$group <- factor(het_df$group, levels = c(lab_high, lab_pool, lab_low))
het_df$horizon <- factor(het_df$outcome, levels = c('y_short', 'y_long'),
                         labels = ENDPOINT_LAB)
het_df$lo <- het_df$est - 1.96 * het_df$se
het_df$hi <- het_df$est + 1.96 * het_df$se

p_het <- ggplot(het_df, aes(est, group, colour = horizon)) +
  geom_vline(xintercept = 0, linetype = 'dashed', colour = GREY) +
  geom_errorbar(aes(xmin = lo, xmax = hi), position = position_dodge(0.42), width = 0.16, linewidth = 0.95) +
  geom_point(position = position_dodge(0.42), size = 3.2) +
  scale_colour_manual(values = setNames(c(DARK_RED, NAVY), ENDPOINT_LAB)) +
  labs(title = 'BNM estimates by prior popularity',
       subtitle = 'The pooled estimate includes records with missing prior popularity.',
       x = 'BNM estimate (log points, 95% CI)', y = NULL) + THEME
save_fig(p_het, 'fig_rd_heterogeneity', w = 6.8, h = 4.0, dir = ID_DIR)

cat('Saved all figures.\n')
