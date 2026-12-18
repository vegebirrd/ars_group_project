"""Acquire public source data and maintain resumable API caches.

Phases:
  reviews           Download Pitchfork album reviews (The Fork mirror -> GitHub)
  billboard         Download US Billboard 200 weekly history (UT Austin dataset)
  artists-wikidata  Resolve artist names to exact English Wikipedia titles via Wikidata
  wiki              Fetch daily Wikimedia human pageviews for resolved artist pages
  releases          (Optional) Fetch exact MusicBrainz release dates for robustness checks
"""
import argparse
import csv
import hashlib
import json
import os
import sys
import threading
import time
import unicodedata
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from urllib.parse import quote

import pandas as pd
import requests

ROOT = Path(__file__).resolve().parent
RAW = ROOT / 'data' / 'raw'

P4K_URL = 'https://raw.githubusercontent.com/olievans123/The-Fork/main/albums.full.json'
BILLBOARD_URL = (
    'https://raw.githubusercontent.com/utdata/rwd-billboard-data/'
    'main/data-out/billboard-200-current.csv'
)
P4K_URLS = list(dict.fromkeys([
    os.environ.get('ARS_P4K_URL')
    or 'https://cdn.jsdelivr.net/gh/olievans123/The-Fork@main/albums.full.json',
    P4K_URL,
]))
BILLBOARD_URLS = list(dict.fromkeys([
    os.environ.get('ARS_BILLBOARD_URL') or 'https://gh-proxy.com/' + BILLBOARD_URL,
    BILLBOARD_URL,
]))
MB_URL = 'https://musicbrainz.org/ws/2'
PAGE_URL = 'https://wikimedia.org/api/rest_v1/metrics/pageviews/per-article'
WIKIDATA_API = 'https://www.wikidata.org/w/api.php'


def key(text):
    return ' '.join(unicodedata.normalize('NFKC', str(text)).casefold().split())


def filename(title, year):
    return f'{hashlib.sha1(title.encode("utf-8")).hexdigest()[:16]}_{year}.json'


class Client:
    def __init__(self, contact=None):
        self.http = requests.Session()
        user_agent = f'PKU-ARS-Research/1.0 ({contact})' if contact else 'PKU-ARS-Research/1.0'
        self.http.headers.update({'User-Agent': user_agent, 'Accept': 'application/json'})
        self.last_mb = 0.0

    def json(self, url, params=None, mb=False, attempts=8):
        """Fetch JSON, retrying transient API/network failures with capped backoff."""
        for attempt in range(attempts):
            if mb:
                time.sleep(max(0, 1.1 - (time.monotonic() - self.last_mb)))
                self.last_mb = time.monotonic()
            try:
                response = self.http.get(url, params=params, timeout=75)
                if response.status_code == 404:
                    return None
                response.raise_for_status()
                return response.json()
            except (requests.RequestException, ValueError) as exc:
                failed = getattr(exc, 'response', None)
                status = getattr(failed, 'status_code', None)
                retryable = status in (429, 500, 502, 503, 504) or status is None
                if not retryable or attempt == attempts - 1:
                    raise
                wait = min(60, 2 ** attempt)
                hint = failed.headers.get('Retry-After') if failed is not None else None
                if hint and str(hint).isdigit():
                    wait = max(wait, int(hint))
                print(f'Transient {status or type(exc).__name__}; '
                      f'retrying in {wait}s ({attempt + 1}/{attempts - 1})', flush=True)
                time.sleep(wait)

    def download(self, url, dest, label=None, attempts=6):
        """Stream a bulk file with progress reporting and HTTP Range resume."""
        dest = Path(dest)
        dest.parent.mkdir(parents=True, exist_ok=True)
        part = dest.with_name(dest.name + '.part')
        label = label or dest.name
        tty = sys.stdout.isatty()
        interval = 0.5 if tty else 5.0

        def human(n):
            if n >= 1048576:
                return f'{n / 1048576:.1f} MB'
            return f'{n / 1024:.0f} KB' if n >= 1024 else f'{n} B'

        def emit(msg):
            if tty:
                print('\r' + msg + '   ', end='', flush=True)
            else:
                print(msg, flush=True)

        for attempt in range(1, attempts + 1):
            offset = part.stat().st_size if part.exists() else 0
            headers = {'Accept-Encoding': 'identity'}
            if offset:
                headers['Range'] = f'bytes={offset}-'
            if attempt == 1:
                print(f'{label}: connecting to {url} ...', flush=True)
            try:
                with self.http.get(url, stream=True, headers=headers,
                                   timeout=(15, 45)) as response:
                    if offset and response.status_code == 206:
                        total = int(response.headers.get('Content-Range', '').split('/')[-1] or 0)
                        mode = 'ab'
                    else:
                        response.raise_for_status()
                        total = int(response.headers.get('Content-Length') or 0)
                        mode, offset = 'wb', 0
                    if response.headers.get('Content-Encoding', 'identity').lower() != 'identity':
                        total = 0
                    if offset and total and offset >= total:
                        part.replace(dest)
                        return dest
                    done = initial = offset
                    start = time.monotonic()
                    last_report = 0.0
                    with part.open(mode) as fh:
                        for chunk in response.iter_content(chunk_size=32768):
                            if not chunk:
                                continue
                            fh.write(chunk)
                            done += len(chunk)
                            now = time.monotonic()
                            if now - last_report < interval and not (total and done >= total):
                                continue
                            last_report = now
                            speed = (done - initial) / max(now - start, 1e-6)
                            pct = f'{100 * done / total:5.1f}%' if total else '   ?  '
                            size = human(done) + (f'/{human(total)}' if total else '')
                            rate = (f'{speed / 1048576:.1f} MB/s' if speed >= 1048576
                                    else f'{speed / 1024:.0f} KB/s')
                            emit(f'{label}: {pct} {size} ({rate})')
                    if tty:
                        print()
                    if total and part.stat().st_size != total:
                        raise IOError(f'Incomplete {label}: {part.stat().st_size:,}/{total:,} bytes')
                    part.replace(dest)
                    print(f'{label}: complete ({human(dest.stat().st_size)})', flush=True)
                    return dest
            except (requests.RequestException, IOError) as exc:
                if attempt == attempts:
                    raise
                wait = min(20, 2 ** (attempt - 1))
                print(f'{label}: stalled ({type(exc).__name__}); retrying in {wait}s', flush=True)
                time.sleep(wait)
        return dest


def progress(label, i, total):
    pct = 100.0 * i / total if total else 100.0
    print(f'{label}: {i:,}/{total:,} ({pct:.1f}%)', flush=True)


def record_bulk_source(source, url, path):
    manifest = RAW / 'sources.csv'
    fields = ['source', 'url', 'retrieved_utc', 'sha256', 'bytes']
    with manifest.open('a', newline='', encoding='utf-8') as fh:
        writer = csv.DictWriter(fh, fieldnames=fields)
        if fh.tell() == 0:
            writer.writeheader()
        writer.writerow(dict(
            source=source,
            url=url,
            retrieved_utc=datetime.now(timezone.utc).isoformat(),
            sha256=hashlib.sha256(path.read_bytes()).hexdigest(),
            bytes=path.stat().st_size,
        ))


def download_with_fallback(client, urls, dest, label, validate=None):
    errors = []
    for i, url in enumerate(urls, 1):
        print(f'{label}: source {i}/{len(urls)} -> {url}', flush=True)
        try:
            client.download(url, dest, label=label, attempts=2)
            info = validate(dest) if validate else None
            return url, info
        except (requests.RequestException, IOError, ValueError, AssertionError) as exc:
            dest.unlink(missing_ok=True)
            dest.with_name(dest.name + '.part').unlink(missing_ok=True)
            errors.append(f'{type(exc).__name__}: {exc}')
            print(f'{label}: source failed ({errors[-1]}); trying next', flush=True)
    raise IOError(f'All sources failed for {label}: ' + ' | '.join(errors))


def validate_reviews(path):
    with path.open(encoding='utf-8') as fh:
        payload = json.load(fh)
    assert isinstance(payload, list) and len(payload) > 1000, 'Unexpected Pitchfork dataset'
    return len(payload)


def validate_billboard(path):
    with path.open(encoding='utf-8', errors='replace') as fh:
        header = fh.readline().strip()
    assert header.startswith('chart_week,current_week'), f'Unexpected Billboard header: {header[:80]!r}'


def download_reviews(client):
    dest = RAW / 'albums.full.json'
    if dest.exists():
        print('Using existing', dest)
        return
    used, count = download_with_fallback(client, P4K_URLS, dest, 'The Fork reviews', validate_reviews)
    record_bulk_source('The Fork', used, dest)
    print('Downloaded', count, 'Pitchfork reviews to', dest)


def download_billboard(client):
    """Download historical US Billboard 200 weekly rankings (visibility proxy, not sales)."""
    dest = RAW / 'billboard_200.csv'
    if dest.exists():
        print('Using existing', dest)
        return
    used, _ = download_with_fallback(client, BILLBOARD_URLS, dest, 'Billboard 200', validate_billboard)
    record_bulk_source('UT Austin Billboard 200', used, dest)
    print('Downloaded Billboard 200 historical rows to', dest)


def wikidata_batch_titles(client, names):
    """Resolve exact English Wikipedia titles for up to 50 artist names in one API call."""
    clean_names = [str(n).strip() for n in names if n is not None and str(n).strip() and '|' not in str(n)]
    if not clean_names:
        return {}
    params = {
        'action': 'wbgetentities',
        'sites': 'enwiki',
        'titles': '|'.join(clean_names),
        'props': 'sitelinks|descriptions',
        'sitefilter': 'enwiki',
        'format': 'json',
    }
    data = client.json(WIKIDATA_API, params) or {}
    entities = data.get('entities')
    if not isinstance(entities, dict):
        return {}
    resolved = {}
    for entity in entities.values():
        if not isinstance(entity, dict):
            continue
        title = (entity.get('sitelinks', {}).get('enwiki') or {}).get('title')
        if not title:
            continue
        desc = (entity.get('descriptions', {}).get('en') or {}).get('value', '')
        status = 'ambiguous' if 'disambiguation' in desc.lower() else 'matched'
        resolved[key(title)] = (title, status)
    return resolved


def download_artists_wikidata(client, limit):
    """Resolve artist names to exact English Wikipedia titles via Wikidata."""
    reviews = pd.read_csv(ROOT / 'data' / 'processed' / 'reviews.csv',
                          dtype=str, keep_default_na=False)
    mapping_file = RAW / 'artist_map.csv'
    columns = ['artist_key', 'artist', 'artist_mbid', 'wiki_title', 'status']
    known = (set(pd.read_csv(mapping_file, dtype=str, keep_default_na=False)['artist_key'])
             if mapping_file.exists() else set())
    pending = (reviews[['artist_key', 'artist']].drop_duplicates('artist_key')
               .loc[lambda d: ~d.artist_key.isin(known)].sort_values('artist'))
    if limit:
        pending = pending.head(limit)
    rows = list(pending.itertuples(index=False))
    print(f'Wikidata identity resolution: {len(known)} cached, {len(rows)} pending')
    mapping_file.parent.mkdir(parents=True, exist_ok=True)
    batches = [rows[i:i + 50] for i in range(0, len(rows), 50)]
    failures = 0
    with mapping_file.open('a', newline='', encoding='utf-8') as fh:
        writer = csv.DictWriter(fh, fieldnames=columns)
        if fh.tell() == 0:
            writer.writeheader()
        for b, batch in enumerate(batches, 1):
            query_names = [str(r.artist) for r in batch if str(r.artist) and '|' not in str(r.artist)]
            try:
                resolved = wikidata_batch_titles(client, query_names)
            except (requests.RequestException, ValueError, TypeError,
                    KeyError, AttributeError) as exc:
                failures += len(batch)
                print(f'Wikidata batch {b} failed ({type(exc).__name__}); '
                      f'not cached, rerun to retry', flush=True)
                time.sleep(5)
                continue
            for r in batch:
                name = str(r.artist)
                hit = resolved.get(key(name)) if name and '|' not in name else None
                if hit and hit[1] == 'matched':
                    title, status = hit[0], 'wikidata_matched'
                elif hit:
                    title, status = '', 'wikidata_ambiguous'
                else:
                    title, status = '', 'wikidata_not_found'
                writer.writerow(dict(artist_key=r.artist_key, artist=name,
                                     artist_mbid='', wiki_title=title, status=status))
            fh.flush()
            progress('Wikidata identity batches', b, len(batches))
            time.sleep(0.25)
    print(f'Wikidata resolution complete; {failures} names in failed batches')


def download_releases(client, limit):
    """Optional: fetch exact album release dates from MusicBrainz (1 req/sec)."""
    path = RAW / 'release_dates.csv'
    cols = ['reviewid', 'release_group_mbid', 'release_date', 'match_status']
    done = (set(pd.read_csv(path, dtype=str, keep_default_na=False).reviewid)
            if path.exists() else set())
    items = pd.read_csv(ROOT / 'data' / 'processed' / 'reviews.csv',
                        dtype=str, keep_default_na=False)
    pending = items.loc[~items.reviewid.isin(done)]
    print(f'Album release lookups remaining: {len(pending):,}')
    with path.open('a', newline='', encoding='utf-8') as fh:
        writer = csv.DictWriter(fh, fieldnames=cols)
        if fh.tell() == 0:
            writer.writeheader()
        for i, r in enumerate(pending.itertuples(index=False), 1):
            if limit and i > limit:
                break
            artist = r.artist.replace('"', '')
            album = r.album.replace('"', '')
            query = f'releasegroup:"{album}" AND artist:"{artist}"'
            result = client.json(MB_URL + '/release-group',
                                 {'query': query, 'fmt': 'json', 'limit': 100}, mb=True) or {}
            exact = []
            for item in result.get('release-groups', []):
                names = ''.join(v.get('name', '') if isinstance(v, dict) else str(v)
                                for v in item.get('artist-credit', []))
                if key(item['title']) == key(r.album) and key(names) == key(r.artist):
                    exact.append(item)
            if len(exact) == 1:
                group = exact[0]
                d = group.get('first-release-date', '')
                date_value = d if len(d) == 10 else ''
                status = 'matched' if date_value else 'partial_date'
                mbid = group['id']
            else:
                mbid, date_value = '', ''
                status = 'ambiguous' if exact else 'not_found'
            writer.writerow(dict(reviewid=r.reviewid, release_group_mbid=mbid,
                                 release_date=date_value, match_status=status))
            fh.flush()
            if i % 100 == 0 or i == len(pending):
                progress('Album release dates', i, len(pending))
    print('Album release date batch complete')


def download_wiki(client, limit):
    """Fetch each article's multi-year daily human pageviews and cache by year."""
    reviews = pd.read_csv(ROOT / 'data' / 'processed' / 'reviews.csv',
                          dtype={'reviewid': str, 'artist_key': str},
                          keep_default_na=False, parse_dates=['review_date'])
    mapping = pd.read_csv(RAW / 'artist_map.csv', dtype=str, keep_default_na=False)
    resolved = reviews.merge(mapping[['artist_key', 'wiki_title']], on='artist_key', how='left',
                             validate='many_to_one')
    override_path = RAW / 'artist_overrides.csv'
    if override_path.exists():
        override = pd.read_csv(override_path, dtype=str, keep_default_na=False)
        resolved = resolved.merge(override[['artist_key', 'wiki_title']], on='artist_key',
                                  how='left', suffixes=('', '_override'), validate='many_to_one')
        resolved['wiki_title'] = resolved['wiki_title_override'].where(
            resolved['wiki_title_override'].fillna('').ne(''), resolved['wiki_title'])
    resolved = resolved[resolved.wiki_title.fillna('').ne('')]
    spans = resolved.groupby('wiki_title').review_date.agg(['min', 'max'])
    last_day = date.today() - timedelta(days=2)
    (RAW / 'wiki').mkdir(parents=True, exist_ok=True)

    jobs = []
    for title, r in spans.iterrows():
        first = max((r['min'] - pd.Timedelta(days=180)).date(), date(2015, 7, 1))
        last = min((r['max'] + pd.Timedelta(days=55)).date(), last_day)
        if first > last:
            continue
        missing = {
            year: RAW / 'wiki' / filename(title, year)
            for year in range(first.year, last.year + 1)
            if not (RAW / 'wiki' / filename(title, year)).exists()
        }
        if missing:
            jobs.append((title, first, last, missing))
    if limit:
        jobs = jobs[:limit]
    print(f'Wikipedia articles: {len(jobs)} to fetch '
          f'({sum(len(j[3]) for j in jobs)} year files missing)', flush=True)
    if not jobs:
        print('Wikipedia batch complete')
        return

    workers = max(1, int(os.environ.get('ARS_WIKI_WORKERS', '4')))
    pace = max(0.0, float(os.environ.get('ARS_WIKI_PACE', '0.5')))
    lock = threading.Lock()
    next_slot = [0.0]
    local = threading.local()

    def session():
        s = getattr(local, 's', None)
        if s is None:
            s = requests.Session()
            s.headers.update(client.http.headers)
            local.s = s
        return s

    def throttle():
        with lock:
            wait = next_slot[0] - time.monotonic()
            if wait > 0:
                time.sleep(wait)
            next_slot[0] = time.monotonic() + pace

    def fetch(url):
        for attempt in range(5):
            throttle()
            try:
                response = session().get(url, timeout=60)
            except requests.RequestException:
                if attempt == 4:
                    raise
                time.sleep(2 ** attempt)
                continue
            if response.status_code == 200:
                return response.json()
            if response.status_code == 404:
                return None
            if response.status_code == 429:
                try:
                    wait = min(30.0, float(response.headers.get('Retry-After') or 5))
                except ValueError:
                    wait = 5.0
                time.sleep(max(1.0, wait))
                continue
            response.raise_for_status()
        raise requests.RequestException('Pageviews retries exhausted')

    def handle(job):
        title, first, last, missing = job
        article = quote(title.replace(' ', '_'), safe='')
        url = (f'{PAGE_URL}/en.wikipedia.org/all-access/user/{article}/daily/'
               f'{first:%Y%m%d}/{last:%Y%m%d}')
        result = fetch(url)
        if result is None:
            empty = json.dumps({'items': [], 'page_not_found': True}, ensure_ascii=False)
            for path in missing.values():
                path.write_text(empty, encoding='utf-8')
            return
        if not isinstance(result, dict):
            raise ValueError('unexpected Pageviews payload')
        by_year = {}
        for item in result.get('items', []):
            year = str(item.get('timestamp', ''))[:4]
            if len(year) == 4:
                by_year.setdefault(year, []).append(item)
        for year, path in missing.items():
            path.write_text(json.dumps({'items': by_year.get(str(year), [])}, ensure_ascii=False),
                            encoding='utf-8')

    failures = 0
    done = 0
    started = time.monotonic()
    with ThreadPoolExecutor(max_workers=workers) as pool:
        futures = {pool.submit(handle, job): job[0] for job in jobs}
        for future in as_completed(futures):
            try:
                future.result()
            except Exception as exc:
                failures += 1
                print(f'Wikipedia article failed ({futures[future]}): {type(exc).__name__}',
                      flush=True)
            done += 1
            if done % 25 == 0 or done == len(jobs):
                rate = done / max(time.monotonic() - started, 1e-6)
                eta = (len(jobs) - done) / max(rate, 1e-6)
                print(f'Wikipedia articles: {done}/{len(jobs)} ({100 * done / len(jobs):.1f}%) '
                      f'| {rate:.2f}/s | ETA {eta / 60:.1f} min', flush=True)
    print(f'Wikipedia batch complete; {failures} failed articles')


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('phase', choices=['reviews', 'artists-wikidata', 'wiki',
                                     'releases', 'billboard'])
    p.add_argument('--contact', default=os.environ.get('ARS_CONTACT'),
                   help='Public repo URL or email for Wikimedia/MusicBrainz User-Agent')
    p.add_argument('--limit', type=int, default=0,
                   help='Max records to fetch in this run (0 = all remaining)')
    a = p.parse_args()
    if a.phase in ('artists-wikidata', 'wiki', 'releases') and not a.contact:
        print('Warning: ARS_CONTACT is unset; set ARS_CONTACT or --contact to reduce throttling.',
              flush=True)
    c = Client(a.contact)
    dispatch = {
        'reviews': lambda: download_reviews(c),
        'billboard': lambda: download_billboard(c),
        'artists-wikidata': lambda: download_artists_wikidata(c, a.limit),
        'wiki': lambda: download_wiki(c, a.limit),
        'releases': lambda: download_releases(c, a.limit),
    }
    dispatch[a.phase]()


if __name__ == '__main__':
    main()
