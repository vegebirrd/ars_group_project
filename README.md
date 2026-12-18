# How Music Criticism Allocates Public Attention in the Streaming Era

*Group project for the Advanced Research Seminar, National School of Development, Peking University.*

![Visual summary of the Pitchfork and Wikipedia attention study](assets/teaser.png)

**Who gets noticed after a Pitchfork review?** We follow English Wikipedia pageviews for eight weeks after an album review. **Study 1** asks how positive and negative reviews predict attention across 4,783 new releases and how the gaps vary by prior popularity and genre. **Study 2** estimates what the Best New Music (BNM) endorsement adds near a score of 8.3 and how quickly that gain fades.

## Key findings

| Finding | What the estimate means |
|---|---|
| **+1.02 log points** | Scores above 8.5 predict greater week 1 growth in artist pageviews than scores in (5, 7]. The gap remains positive in weeks 5–8. |
| **+49%** | The local BNM estimate is largest in week 1. It falls to +15% in weeks 5–8. The within-review test of the decline gives p = 0.034. |
| **31×** | In week 1, the most popular quartile gains 1,331 daily views at the median versus 43 for the least popular. The least popular quartile grows faster in percentage terms. |

### Motivation and predictions

When [attention is scarce](https://gwern.net/doc/design/1971-simon.pdf), an editorial recommendation helps listeners choose whom to look up. We expect more traffic for BNM recipients than for similarly rated albums without the award. [Cabral, Franco and Mitchell (2021)](https://matthewmitchelltoronto.weebly.com/uploads/7/9/2/2/79227464/pitchfork_2021_jie.pdf) study BNM and Last.fm listening. We trace **interest in the artist** and ask how the answer changes with the time window and the measure of attention.

Two findings outside music motivate the comparisons. [Merton's Matthew effect](https://pubmed.ncbi.nlm.nih.gov/5634379/) predicts advantages for established names, yet [Azoulay, Stuart and Wang](https://www.nber.org/papers/w18625) find larger citation gains for lower-status scientists after an award. A new signal may be especially informative about little-known artists. [Berger, Sorensen and Rasmussen](https://www.gsb.stanford.edu/faculty-research/publications/positive-effects-negative-publicity-when-negative-reviews-increase) find that negative reviews raised sales of books by little-known authors. If curiosity works similarly here, negative reviews should predict more visits than middling ones.

## Data and measurement

We start with 10,586 album reviews in 2016–2025. We link 6,601 to artist pages. Of the 5,453 isolated reviews with usable baseline, pre-trend and week 1 data, 670 cover older albums. The remaining **4,783 reviews of 2,685 artists** form the main sample. A review is isolated if the same artist has no other review within 56 days on either side. We classify an album as older when the original release year precedes the review year by more than two years. Older albums account for 80% of scores above 8.5 and received no BNM in this sample.

Day 0 is publication day. Each interval includes both endpoints. Write V for mean daily views in a window. The main outcome is **log(1 + V) minus log(1 + baseline views)**. We cluster regression standard errors by artist.

| Window | Days | Variable or use |
|---|---:|---|
| Prior popularity | −180 to −61 | `pop_log`, log of one plus mean daily views |
| Pre-trend | −56 to −29 | `pretrend`, difference in log views between the second and first 14-day blocks |
| Baseline | −28 to −8 | `pre_log`, common reference for all outcomes |
| Prior week | −7 to −1 | `lead_week`, change from baseline before publication |
| Week 1 | 0 to 6 | `y_short`, immediate response |
| Weeks 2–4 | 7 to 27 | `y_medium`, subsequent three weeks |
| Weeks 5–8 | 28 to 55 | `y_long`, final observed four weeks |

**Change over time** uses `y_persistence = y_long − y_short` within a review. **Extra daily views** use `abs_short = week 1 mean − baseline mean`. We require 80% daily coverage in each window and 90% for prior popularity. One review lacks sufficient coverage in weeks 2–4, leaving 4,782 observations in Study 1 and 1,342 in the main Study 2 regression for that window.

## Study 1 · Positive and negative reviews across artists and genres

**Model and assumptions.** For each window, OLS compares each score band with (5, 7], controlling for log baseline views, the pre-trend, year fixed effects and genre fixed effects. Bands have distinct intercepts and common control slopes. Two extensions use the 4,652 releases with prior popularity data. Finding 1B interacts score bands with prior log views. Finding 1C interacts score bands with genre, including prior log views as an additive control. All observations are reviewed albums. The differences can reflect publicity around the release as well as editorial selection.

### Finding 1A · Acclaim outpaces negative reviews

<!-- scores:start -->

| Score | Week 1 | Weeks 2–4 | Weeks 5–8 | Billboard 200 (pp) |
|---|---:|---:|---:|---:|
| ≤5 | +0.053 (0.046) | -0.039 (0.040) | -0.018 (0.043) | +5.0 (3.6) |
| (7, 8.5] | +0.168 (0.019) | +0.081 (0.015) | +0.062 (0.015) | -1.5 (1.1) |
| >8.5 | +1.023 (0.081) | +0.583 (0.060) | +0.381 (0.057) | +22.6 (4.7) |

<!-- scores:end -->

The first three estimates in each row measure differences in log growth with artist-clustered standard errors in parentheses. Comparing the two extremes directly, week 1 growth is **0.970 log points higher** for acclaimed albums than for negatively reviewed ones (SE 0.091, p < 0.001). This contrast uses a refitted reference group so its standard error accounts for covariance. The last column measures Billboard 200 presence in percentage points on chart dates 14–70 days after publication, controlling for chart presence on days −56 to −7. Scores above 8.5 predict a 22.6 percentage point higher probability of charting. For negative reviews (≤5), the week 1 difference is small and imprecise (p = 0.246), with little evidence of a popularity interaction (p = 0.775).

### Finding 1B · Who gains depends on the measure

Among the 4,652 releases with prior data, the gap for scores above 8.5 shrinks as prior log views rise (interaction −0.202, SE 0.035). In a separate model with a quadratic score term, the continuous score × prior log views interaction is −0.033 (SE 0.006).

<!-- popularity:start -->

| Prior popularity | Reviews | Median growth | Median extra views per day |
|---|---:|---:|---:|
| Q1 | 1,159 | 143% | 43 |
| Q2 | 1,165 | 93% | 155 |
| Q3 | 1,162 | 56% | 312 |
| Q4 | 1,166 | 39% | 1,331 |

<!-- popularity:end -->

Q1 and Q4 are the least and most popular quartiles within each review year. Both columns summarize the same reviews across all scores. Percentage growth uses 100 × (exp(y_short) − 1) before taking the median. A smaller baseline makes the same number of extra visits count for more in percentage terms. The 31× ratio compares median extra visits across quartiles.

### Finding 1C · How the gaps vary by genre

We estimate genre-specific differences from (5, 7] in one model. The genre comes from the first listed genre on the review. The table covers all seven groups. Counts refer to the relevant score band. The gap columns give log points and artist-clustered standard errors.

<!-- genres:start -->

| Genre | Reviews | N ≤5 | Negative gap (SE) | N >8.5 | Acclaim gap (SE) |
|---|---:|---:|---:|---:|---:|
| Rock | 1,722 | 56 | +0.110 (0.068) | 40 | +0.921 (0.142) |
| Hip-Hop | 782 | 50 | +0.015 (0.091) | 11 | +1.058 (0.212) |
| Pop/R&B | 755 | 39 | +0.089 (0.102) | 21 | +1.074 (0.147) |
| Electronic | 605 | 13 | -0.231 (0.107) | 3 | +1.552 (0.057) |
| Experimental | 361 | 2 | +0.102 (0.181) | 4 | +1.375 (0.278) |
| Other | 329 | 6 | +0.181 (0.218) | 8 | +1.202 (0.213) |
| Jazz | 98 | 0 | — | 3 | +0.053 (0.373) |

<!-- genres:end -->

**Rock, Hip-Hop and Pop/R&B** show similar acclaim gaps, ranging from 0.92 to 1.07 log points. Joint tests of equality across these three yield p = 0.729 for acclaim and p = 0.701 for negative reviews.

Across **all seven** groups, the acclaim gaps differ (joint p < 0.001). Each of the four smaller groups has just 3–8 scores above 8.5. In Electronic, for example, three such reviews cover two artists. The estimates in these cells are sensitive to individual releases. No Jazz review scores 5 or below, so the negative-review test covers six groups (p = 0.139). A dash marks the unobserved comparison.

The original continuous-score model tests a different question. It allows a separate linear score slope by genre with common quadratic curvature. The joint test across all seven slopes gives p = 0.174. The new band model allows the tails to vary separately.

## Study 2 · Best New Music endorsement

### Model and identifying assumptions

At 8.2, 14 of 54 releases received BNM. At 8.3, 58 of 68 did. We infer a **fuzzy regression discontinuity** from this change in award frequency. Pitchfork retains editorial discretion. Treatment includes the label and its associated visibility, such as the [BNM filter in the Reviews Explorer](https://pitchfork.com/news/how-to-use-the-pitchfork-reviews-explorer/).

Let R = score − 8.3 and Z = 1[R ≥ 0]. We instrument BNM with Z in a local two-stage least squares model. Both stages include R, Z × R and the Study 1 controls. The main window contains 1,343 reviews at 13 scores from 7.7 to 8.9. For a half-window h, we keep |R| ≤ h and use triangular weights 1 − |R| / (h + 0.05), which taper to zero half a score bin beyond the window. The local estimate applies to albums whose award changes at the threshold.

| Assumption | Reasoning and evidence |
|---|---|
| Relevance | The fitted jump in award probability is +0.700 (SE 0.049, F = 206.4). The raw change from 8.2 to 8.3 is 59.4 percentage points. The regression fits separate slopes over the full window. |
| Continuity and no precise sorting | Without the endorsement, expected growth should be smooth at 8.3. The counts at 8.2, 8.3 and 8.4 are 54, 68 and 64 (three-bin test p = 0.351 under locally linear mass). Pre-review gaps are +0.043 for baseline, +0.021 for pre-trend and −0.032 for prior popularity. |
| Exclusion | Only the endorsement and its promotion should generate a jump. Older albums received no BNM and show a small estimated jump at 8.3 (+0.065, SE 0.120, n = 339). A response to the score itself would threaten this interpretation. |
| Monotonicity | The steep rise in award rates fits the assumption that crossing 8.3 would never cost an album its award. Individual counterfactual awards are unobserved. |

### Finding 2A · BNM raises first-week pageviews

The fitted week 1 jump in pageview growth is +0.279 log points (SE 0.111). Dividing by the fitted award jump gives **+0.398 log points** before rounding the inputs. The estimated percentage gain is 100 × (exp(0.398) − 1) ≈ 49% on the geometric scale of one plus mean daily views.

### Finding 2B · The gain fades

<!-- endorsement:start -->

| Window | Reviews | Log points | SE | p | Estimated change |
|---|---:|---:|---:|---:|---:|
| Week 1 | 1,343 | +0.398 | 0.152 | 0.009 | +49% |
| Weeks 2–4 | 1,342 | +0.290 | 0.112 | 0.009 | +34% |
| Weeks 5–8 | 1,343 | +0.140 | 0.096 | 0.145 | +15% |

<!-- endorsement:end -->

The table reports endorsement effects from two-stage least squares over the three windows. We directly test whether the effect falls using weeks 5–8 minus week 1 for the same reviews. The change is **−0.258 log points** (SE 0.121, p = 0.034). The final window alone does not distinguish a positive residual effect from zero.

### Sensitivity and extensions

- **Bandwidth.** Week 1 estimates for h = 0.40, 0.50, 0.60, 0.75 and 1.00 are +0.529, +0.406, +0.398, +0.414 and +0.443. Moving the cutoff to 8.2 gives +0.287 (p = 0.105). The score distribution shows heaping at 8.0, where the placebo estimate is +0.109 (p = 0.047) and the window overlaps 8.3.
- **Release momentum.** The prior-week jump is +0.148 (p = 0.124). Controlling for prior-week growth gives +0.260 (p = 0.026). Measuring the change from that week to week 1 gives +0.187 (p = 0.121).
- **Prior popularity.** Among 1,303 local reviews with prior data, the week 1 estimates below versus at or above the median are +0.617 and +0.114. In weeks 5–8 they are +0.296 and −0.011. Fully interacted models with shared artist clusters give p = 0.108 and 0.118 for the differences. Larger point estimates for lesser-known artists leave the difference uncertain.
- **Matching.** A supplemental matched regression gives +0.868 in week 1 without matching on score. The treated and comparison albums average 8.52 and 7.09. This comparison includes substantial score differences.

## Conclusion and limitations

Acclaim predicts more growth than negative reviews, with similar acclaim gaps in the three largest genres. Near the BNM threshold, the estimated endorsement boost peaks in week 1 and declines by weeks 5–8. Across reviews, lesser-known artists grow faster proportionally while established artists add more daily visits.

Wikipedia pageviews capture information seeking and can include repeat visits. The available data do not track individual readers or precise release timing. Editors may set ratings and awards together. The local interpretation depends on the assumptions above, the coarse score grid and the handling of release publicity. The study follows eight weeks of pageviews.

## Reproduction

### Reproduce the analysis

Use Python 3.11 or newer, R 4.2 or newer, and the dependencies below. Run commands from the project root.

```bash
conda create -n ars python=3.11 -y
conda activate ars
python -m pip install -r requirements.txt
Rscript -e 'install.packages(c("fixest", "ggplot2"), repos = "https://cloud.r-project.org")'
```

Choose one pipeline mode. Set `ARS_CONTACT` to a real project URL or contact address when fetching Wikimedia data. Network responses are cached locally. New downloads can change coverage as the sources evolve.

```bash
DRY_RUN=1 ./run_all.sh                    # Preview the steps
./run_all.sh                              # Download, prepare, estimate and plot
SKIP_DOWNLOAD=1 SKIP_PREP=0 ./run_all.sh  # Rebuild from a local raw cache
SKIP_DOWNLOAD=1 ./run_all.sh              # Reuse processed data
```

### Code map

| File | Role |
|---|---|
| [download.py](download.py) · [run_all.sh](run_all.sh) | Data acquisition, caching and pipeline orchestration |
| [prepare.py](prepare.py) | Deduplication, artist mapping, daily panel, window coverage, sample flow and chart matching |
| [common.R](common.R) | Shared samples, time labels, score bins and uncertainty helpers |
| [rq1.R](rq1.R) · [rq2.R](rq2.R) | Study 1, score comparisons, popularity and genre interactions. Outputs use the original rq1 and rq2 prefixes |
| [identification.R](identification.R) | Study 2, local IV, diagnostics, subgroup tests and matching in `outputs/identification/` |
| [make_figures.R](make_figures.R) | Full analysis figures |

Original script names, variable names and sample-flow IDs remain available for existing workflows. Raw data, processed panels, analysis outputs, logs, personal settings and course examples stay outside version control.

### Data sources and credits

| Source | Use |
|---|---|
| [The Fork](https://github.com/olievans123/The-Fork) | Review dates, scores, BNM status, release years and genres |
| [Wikidata](https://www.wikidata.org/wiki/Wikidata:APIs) | Artist names linked to English Wikipedia titles. Ambiguous names and incomplete matches affect coverage |
| [Wikimedia Pageviews](https://doc.wikimedia.org/generated-data-platform/aqs/analytics-api/) | Daily user pageviews from day −180 to day 55. The 1,557,836 review-day slots include missing observations |
| [UT Austin Billboard 200](https://utdata.github.io/rwd-billboard-data/) | Weekly album rankings. All 200 ranks must be available. Unmatched titles count as absent, so title variants can understate chart presence |
