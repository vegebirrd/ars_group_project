"""Build standardized analysis tables from downloaded raw data.

Phases:
  reviews    Parse Pitchfork reviews (2016-2025) into data/processed/reviews.csv
  panel      Build event-level and daily Wikipedia panels (events.csv, wiki_daily.csv)
  billboard  Join Billboard 200 weekly chart listings (billboard_events.csv)
"""
import argparse
import hashlib
import json
import re
import time
import unicodedata
from pathlib import Path

import numpy as np
import pandas as pd

ROOT = Path(__file__).resolve().parent
RAW = ROOT / 'data' / 'raw'
OUT = ROOT / 'data' / 'processed'
OUT.mkdir(parents=True, exist_ok=True)


def key(text):
    return ' '.join(unicodedata.normalize('NFKC', str(text)).casefold().split())


def filename(title, year):
    return f'{hashlib.sha1(title.encode("utf-8")).hexdigest()[:16]}_{year}.json'


def reviews(start_year=2016, end_year=2025):
    records = json.loads((RAW / 'albums.full.json').read_text(encoding='utf-8'))
    df = pd.DataFrame(records)
    df['review_date'] = pd.to_datetime(df['date'], format='ISO8601', utc=True, errors='coerce').dt.tz_convert(None).dt.normalize()
    df = df[df.review_date.dt.year.between(start_year, end_year)].copy()
    df['score'] = pd.to_numeric(df['score'], errors='coerce')
    df = df[df.score.between(0, 10) & df.artist.notna() & df.title.notna()].copy()
    df['artist'] = df.artist.astype(str).str.strip()
    df['album'] = df.title.astype(str).str.strip()
    df = df[(df.artist != '') & (df.album != '')].copy()
    df['url'] = df['url'].fillna('')
    df['source_key'] = df.apply(
        lambda r: r['url'] if r['url']
        else f"{r['artist']}|{r['album']}|{r['review_date'].date()}|{r['score']}",
        axis=1,
    )
    df['reviewid'] = df.source_key.map(lambda x: 'p4k_' + hashlib.sha1(x.encode('utf-8')).hexdigest()[:16])
    df = df.drop_duplicates('reviewid')
    df['artist_key'] = df.artist.map(key)
    df['release_year'] = pd.to_numeric(df['releaseYear'], errors='coerce')
    if 'originalYear' in df:
        df['release_year'] = pd.to_numeric(df['originalYear'], errors='coerce').fillna(df['release_year'])
    df['genre'] = df['genres'].map(lambda g: g[0] if isinstance(g, list) and g else 'Unknown')
    df['year'] = df.review_date.dt.year
    # Reissue / retrospective classic review indicator: original release > 2 years before review.
    df['is_reissue'] = (df['release_year'].notna() & (df['year'] - df['release_year']).gt(2)).astype(int)
    if 'bnm' not in df or not df['bnm'].isin([True, False]).all():
        raise ValueError('Each review must have an observed boolean BNM flag')
    df['bnm'] = df['bnm'].astype(int)
    df['genre_all'] = df['genres'].map(lambda g: '|'.join(g) if isinstance(g, list) else '')
    columns = ['reviewid', 'artist_key', 'artist', 'album', 'score', 'review_date',
               'year', 'genre', 'genre_all', 'release_year', 'is_reissue', 'bnm', 'url']
    df[columns].sort_values(['review_date', 'reviewid']).to_csv(OUT / 'reviews.csv', index=False)
    print(f'Pitchfork reviews {start_year}-{end_year}: {len(df):,}, artists: {df.artist_key.nunique():,}')


def mean_window(row, start, end, coverage=0.8):
    part = row.loc[start:end].dropna()
    return float(part.mean()) if len(part) >= (end - start + 1) * coverage else np.nan


def genre_group(x):
    s = str(x).lower()
    if 'hip' in s or 'rap' in s:
        return 'Hip-Hop'
    if 'electronic' in s or 'dance' in s:
        return 'Electronic'
    if 'jazz' in s:
        return 'Jazz'
    if 'pop' in s or 'r&b' in s:
        return 'Pop/R&B'
    if any(v in s for v in ['rock', 'metal', 'punk']):
        return 'Rock'
    if 'experimental' in s:
        return 'Experimental'
    return 'Other'


def panel():
    reviews_df = pd.read_csv(OUT / 'reviews.csv', dtype={'reviewid': str, 'artist_key': str, 'artist': str, 'album': str},
                             keep_default_na=False, parse_dates=['review_date'])
    for col in ['score', 'year', 'release_year', 'is_reissue', 'bnm']:
        reviews_df[col] = pd.to_numeric(reviews_df[col], errors='coerce')
    artist_map = pd.read_csv(RAW / 'artist_map.csv', dtype=str, keep_default_na=False)
    df = reviews_df.merge(artist_map[['artist_key', 'wiki_title', 'status']],
                          on='artist_key', how='left', validate='many_to_one')
    df[['wiki_title', 'status']] = df[['wiki_title', 'status']].fillna('')
    override_path = RAW / 'artist_overrides.csv'
    if override_path.exists():
        override = pd.read_csv(override_path, dtype=str, keep_default_na=False)
        df = df.merge(override[['artist_key', 'wiki_title']], on='artist_key', how='left',
                      suffixes=('', '_override'), validate='many_to_one')
        verified = df['wiki_title_override'].fillna('').str.strip().ne('')
        df.loc[verified, 'wiki_title'] = df.loc[verified, 'wiki_title_override']
        df.drop(columns='wiki_title_override', inplace=True)
        df.loc[verified, 'status'] = 'manual_verified'
    df['genre_group'] = df.genre.map(genre_group)
    df['artist_cluster'] = df.artist_key

    # Exclude overlapping reviews of the same artist within +/- 56 days.
    df = df.sort_values(['artist_cluster', 'review_date']).copy()
    previous = df.groupby('artist_cluster').review_date.diff().dt.days
    following = -df.groupby('artist_cluster').review_date.diff(-1).dt.days
    df['isolated_56d'] = (previous.isna() | previous.gt(56)) & (following.isna() | following.gt(56))

    page_cache = {}
    # The same daily timestamps recur across thousands of article caches.
    timestamps = {}

    def read_year_cache(path):
        for attempt in range(6):
            try:
                return json.loads(path.read_text()) if path.exists() else {'items': []}
            except OSError:
                if attempt == 5:
                    raise
                time.sleep(5 * (attempt + 1))

    daily_parts = []
    feature_rows = []
    for i, e in enumerate(df.itertuples(index=False), 1):
        if not e.wiki_title:
            continue
        event_date = e.review_date
        day_index = pd.date_range(event_date - pd.Timedelta(days=180),
                                  event_date + pd.Timedelta(days=55), freq='D')
        daily_views = []
        for dt in day_index:
            k = (e.wiki_title, dt.year)
            if k not in page_cache:
                raw = read_year_cache(RAW / 'wiki' / filename(*k))
                page_cache[k] = {}
                for item in raw['items']:
                    stamp = item['timestamp']
                    if stamp not in timestamps:
                        timestamps[stamp] = pd.to_datetime(stamp, format='%Y%m%d%H')
                    page_cache[k][timestamps[stamp]] = float(item['views'])
            daily_views.append(page_cache[k].get(dt, np.nan))
        days = np.arange(-180, 56)
        series = pd.Series(daily_views, index=days, dtype=float)
        base = mean_window(series, -28, -8)
        short = mean_window(series, 0, 6)
        mid = mean_window(series, 7, 27)
        long = mean_window(series, 28, 55)
        # Non-overlapping pre-baseline windows strictly before [-28, -8]
        # to avoid mechanical coupling between pretrend and y_* = log1p(post) - log1p(base).
        early = mean_window(series, -56, -43)
        late = mean_window(series, -42, -29)
        prior = mean_window(series, -180, -61, coverage=0.9)

        def change(post):
            return np.log1p(post) - np.log1p(base) if pd.notna(post) and pd.notna(base) else np.nan

        feature_rows.append(dict(
            reviewid=e.reviewid,
            base=base,
            short=short,
            medium=mid,
            long=long,
            prior=prior,
            pretrend=(np.log1p(late) - np.log1p(early)) if pd.notna(late) and pd.notna(early) else np.nan,
            y_short=change(short),
            y_medium=change(mid),
            y_long=change(long),
            y_persistence=(np.log1p(long) - np.log1p(short)) if pd.notna(long) and pd.notna(short) else np.nan,
            abs_short=short - base,
            abs_long=long - base,
            pre_log=np.log1p(base),
            pop_log=np.log1p(prior),
            observed_days=int(series.notna().sum()),
        ))
        daily_parts.append(pd.DataFrame({
            'reviewid': e.reviewid,
            'artist_key': e.artist_key,
            'date': day_index,
            'event_day': days,
            'views': daily_views,
        }))
        if i % 1000 == 0:
            print(f'Processed review events: {i:,}/{len(df):,}', flush=True)

    daily = (pd.concat(daily_parts, ignore_index=True) if daily_parts
             else pd.DataFrame(columns=['reviewid', 'artist_key', 'date', 'event_day', 'views']))
    features = pd.DataFrame(feature_rows)
    if features.empty or not features.y_short.notna().any():
        raise ValueError('No usable Wikipedia windows. Check local artist mapping and pageview caches.')
    df = df.merge(features, on='reviewid', how='left', validate='one_to_one')
    df = df.sort_values(['review_date', 'reviewid'])
    df.to_csv(OUT / 'events.csv', index=False)
    daily.to_csv(OUT / 'wiki_daily.csv', index=False)

    rq1_ok = df.y_short.notna() & df.pretrend.notna() & df.isolated_56d
    rq2_ok = rq1_ok & df.pop_log.notna()
    stages = [
        ('all_eligible_reviews', len(df)),
        ('resolved_artist_page', int(df.wiki_title.ne('').sum())),
        ('valid_short_window', int(df.y_short.notna().sum())),
        ('valid_long_window', int(df.y_long.notna().sum())),
        ('valid_prior_popularity', int(df.pop_log.notna().sum())),
        ('RQ1_isolated_all', int(rq1_ok.sum())),
        ('RQ1_isolated_new_releases', int((rq1_ok & df.is_reissue.eq(0)).sum())),
        ('RQ1_isolated_reissues', int((rq1_ok & df.is_reissue.eq(1)).sum())),
        ('RQ2_isolated_new_releases_with_prior', int((rq2_ok & df.is_reissue.eq(0)).sum())),
    ]
    pd.DataFrame(stages, columns=['stage', 'n_events']).to_csv(OUT / 'sample_flow.csv', index=False)

    df['score_band'] = pd.cut(df.score, bins=[-np.inf, 5, 7, 8.5, np.inf],
                              labels=['<=5', '(5,7]', '(7,8.5]', '>8.5'])
    df['rq1_usable'] = rq1_ok
    df['rq1_new'] = rq1_ok & df.is_reissue.eq(0)
    df['rq2_new'] = rq2_ok & df.is_reissue.eq(0)
    coverage = df.groupby(['year', 'score_band'], observed=True).agg(
        eligible_reviews=('reviewid', 'size'),
        wiki_matched=('wiki_title', lambda x: (x != '').sum()),
        rq1_events=('rq1_usable', 'sum'),
        rq1_new_releases=('rq1_new', 'sum'),
        rq2_new_releases=('rq2_new', 'sum'),
    ).reset_index()
    coverage.to_csv(OUT / 'sample_coverage_by_year_score.csv', index=False)

    print('Panel:', len(daily), 'review-days;', len(features), 'Wikipedia-linked review events')
    print(pd.DataFrame(stages, columns=['stage', 'n_events']).to_string(index=False))


def billboard():
    """Join historical Billboard 200 chart listings to Pitchfork reviews."""
    reviews_df = pd.read_csv(OUT / 'reviews.csv', dtype={'reviewid': str, 'artist': str, 'album': str},
                             keep_default_na=False, parse_dates=['review_date'])
    source = pd.read_csv(RAW / 'billboard_200.csv', low_memory=False, keep_default_na=False)
    source['chart_week'] = pd.to_datetime(source['chart_week'], errors='coerce').dt.normalize()
    source['rank'] = pd.to_numeric(source['current_week'], errors='coerce')
    source = source[source.chart_week.notna() & source['rank'].between(1, 200)].copy()

    # Establish calendar coverage before deduplicating normalized names.
    ranks = source.groupby('chart_week')['rank'].nunique()
    all_weeks = set(ranks.index[ranks.eq(200)])

    def norm(t):
        t = unicodedata.normalize('NFKD', str(t)).casefold()
        t = ''.join(x for x in t if not unicodedata.combining(x))
        t = t.replace('&', ' and ')
        # Keep non-Latin words, and distinguish symbol-only titles like '=' and '-'.
        return ' '.join(re.findall(r'[^\W_]+', t)) or t.strip()

    source['artist_norm'] = source.performer.map(norm)
    source['album_norm'] = source.title.map(norm)
    # Missing keys must never count as exact matches.
    source = source[source.artist_norm.ne('') & source.album_norm.ne('')]
    source = source.sort_values('rank').drop_duplicates(['chart_week', 'artist_norm', 'album_norm'])
    reviews_df['artist_norm'] = reviews_df.artist.map(norm)
    reviews_df['album_norm'] = reviews_df.album.map(norm)

    # Verified title variants are versioned separately from the raw cache.
    # A local override, when present, takes priority.
    for override_path in (ROOT / 'data' / 'billboard_aliases.csv', RAW / 'billboard_overrides.csv'):
        if not override_path.exists():
            continue
        overrides = pd.read_csv(override_path, dtype=str, keep_default_na=False)
        overrides['artist_norm'] = overrides.chart_performer.map(norm)
        overrides['album_norm'] = overrides.chart_title.map(norm)
        if overrides.reviewid.duplicated().any():
            raise ValueError(f'Duplicate review IDs in {override_path}')
        reviews_df = reviews_df.merge(overrides[['reviewid', 'artist_norm', 'album_norm']],
                                      on='reviewid', how='left', suffixes=('', '_manual'),
                                      validate='one_to_one')
        for col in ['artist_norm', 'album_norm']:
            reviews_df[col] = reviews_df[col + '_manual'].where(
                reviews_df[col + '_manual'].fillna('').ne(''), reviews_df[col])
            reviews_df = reviews_df.drop(columns=col + '_manual')

    found = source[['artist_norm', 'album_norm']].drop_duplicates()
    found['matched_to_any_chart_record'] = True
    reviews_df = reviews_df.merge(found, on=['artist_norm', 'album_norm'], how='left', validate='many_to_one')
    reviews_df['matched_to_any_chart_record'] = reviews_df.matched_to_any_chart_record.eq(True)
    matches = reviews_df.merge(source[['artist_norm', 'album_norm', 'chart_week', 'rank']],
                               on=['artist_norm', 'album_norm'], how='left', validate='many_to_many')
    matches['offset_days'] = (matches.chart_week - matches.review_date).dt.days
    weekly = matches[matches.offset_days.between(-56, 70)].copy()
    weekly[['reviewid', 'artist', 'album', 'review_date', 'chart_week', 'offset_days', 'rank']].to_csv(
        OUT / 'billboard_weekly.csv', index=False)

    chart_rows = []
    obs_by_review = dict(tuple(weekly.groupby('reviewid')))
    empty_obs = weekly.iloc[0:0]
    for e in reviews_df.itertuples(index=False):
        weeks_pre = pd.date_range(e.review_date - pd.Timedelta(days=56),
                                  e.review_date - pd.Timedelta(days=7), freq='W-SAT')
        weeks_post = pd.date_range(e.review_date + pd.Timedelta(days=14),
                                   e.review_date + pd.Timedelta(days=70), freq='W-SAT')
        complete = all(w in all_weeks for w in weeks_pre) and all(w in all_weeks for w in weeks_post)
        obs = obs_by_review.get(e.reviewid, empty_obs)
        before = obs[obs.offset_days.between(-56, -7)]
        after = obs[obs.offset_days.between(14, 70)]
        chart_rows.append(dict(
            reviewid=e.reviewid,
            chart_weeks_available=complete,
            exact_chart_match=bool(e.matched_to_any_chart_record),
            charted_pre=int(before['rank'].notna().any()) if complete else np.nan,
            charted_post=int(after['rank'].notna().any()) if complete else np.nan,
            chart_weeks_post=int(after['rank'].notna().sum()) if complete else np.nan,
            best_rank_post=float(after['rank'].min()) if after['rank'].notna().any() and complete else np.nan,
        ))
    result = pd.DataFrame(chart_rows)
    result.to_csv(OUT / 'billboard_events.csv', index=False)
    unmatched = reviews_df.loc[~reviews_df.matched_to_any_chart_record, ['reviewid', 'artist', 'album']].copy()
    unmatched.to_csv(OUT / 'billboard_unmatched.csv', index=False)
    print('Billboard events:', len(result),
          '; historical album matches:', int(result.exact_chart_match.sum()),
          '; eligible chart coverage:', int(result.chart_weeks_available.sum()))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('phase', choices=['reviews', 'panel', 'billboard'])
    p.add_argument('--start-year', type=int, default=2016)
    p.add_argument('--end-year', type=int, default=2025)
    a = p.parse_args()
    {'reviews': lambda: reviews(a.start_year, a.end_year),
     'panel': panel,
     'billboard': billboard}[a.phase]()


if __name__ == '__main__':
    main()
