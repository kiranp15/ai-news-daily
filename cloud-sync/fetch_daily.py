#!/usr/bin/env python3
"""
Hourly AI Daily Top 20 Fetcher (Zero external dependencies).
Fetches all curated AI industry sources, scores & deduplicates,
enforces max-4-per-source diversity, and writes docs/days.json.
"""

import concurrent.futures
import email.utils
import html
import json
import os
import re
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from datetime import datetime, timedelta, timezone

# Default to IST (+05:30); override via TZ_OFFSET_MINUTES env var if needed
TZ_OFFSET_MINUTES = int(os.environ.get("TZ_OFFSET_MINUTES", "330"))
LOCAL_TZ = timezone(timedelta(minutes=TZ_OFFSET_MINUTES))

ROOT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DOCS_DIR = os.path.join(ROOT_DIR, "docs")
DAYS_JSON_PATH = os.path.join(DOCS_DIR, "days.json")
RAW_ARCHIVE_PATH = os.path.join(ROOT_DIR, "cloud-sync", "raw_archive.json")

HEADERS = {
    "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
    "Accept": "application/rss+xml, application/atom+xml, application/xml, text/xml, application/json, */*",
}

SOURCES = [
    {
        "id": "stayingahead-daily",
        "name": "Staying Ahead (Vaibhav)",
        "url": "https://payloadcms.stayingahead.ai/api/dispatches?limit=15&sort=-publishedDate",
        "kind": "stayingAhead",
        "category": "AI Engineering",
        "weight": 58,
    },
    {
        "id": "vaibhav-sisinty-yt",
        "name": "Vaibhav Sisinty",
        "url": "https://www.youtube.com/feeds/videos.xml?channel_id=UClXAalunTPaX1YV185DWUeg",
        "kind": "rss",
        "category": "AI Engineering",
        "weight": 55,
    },
    {
        "id": "openai-news",
        "name": "OpenAI",
        "url": "https://openai.com/news/rss.xml",
        "kind": "rss",
        "category": "Frontier Labs",
        "weight": 50,
    },
    {
        "id": "deepmind-blog",
        "name": "Google DeepMind",
        "url": "https://deepmind.google/blog/rss.xml",
        "kind": "rss",
        "category": "Frontier Labs",
        "weight": 48,
    },
    {
        "id": "google-ai-blog",
        "name": "Google AI Blog",
        "url": "https://blog.google/technology/ai/rss/",
        "kind": "rss",
        "category": "Frontier Labs",
        "weight": 45,
    },
    {
        "id": "huggingface-blog",
        "name": "Hugging Face",
        "url": "https://huggingface.co/blog/feed.xml",
        "kind": "rss",
        "category": "Open Source",
        "weight": 44,
    },
    {
        "id": "simon-willison",
        "name": "Simon Willison",
        "url": "https://simonwillison.net/atom/everything/",
        "kind": "rss",
        "category": "AI Engineering",
        "weight": 42,
    },
    {
        "id": "techcrunch-ai",
        "name": "TechCrunch AI",
        "url": "https://techcrunch.com/category/artificial-intelligence/feed/",
        "kind": "rss",
        "category": "Industry & Enterprise",
        "weight": 32,
    },
    {
        "id": "theverge-ai",
        "name": "The Verge AI",
        "url": "https://www.theverge.com/rss/ai-artificial-intelligence/index.xml",
        "kind": "rss",
        "category": "Industry & Enterprise",
        "weight": 30,
    },
    {
        "id": "venturebeat-ai",
        "name": "VentureBeat AI",
        "url": "https://venturebeat.com/category/ai/feed/",
        "kind": "rss",
        "category": "Industry & Enterprise",
        "weight": 32,
    },
    {
        "id": "mit-tech-review-ai",
        "name": "MIT Tech Review",
        "url": "https://www.technologyreview.com/topic/artificial-intelligence/feed",
        "kind": "rss",
        "category": "Industry & Enterprise",
        "weight": 36,
    },
    {
        "id": "arstechnica-ai",
        "name": "Ars Technica AI",
        "url": "https://feeds.arstechnica.com/arstechnica/technology-lab",
        "kind": "rss",
        "category": "AI Engineering",
        "weight": 34,
    },
    {
        "id": "hn-ai-top",
        "name": "Hacker News AI",
        "url": "https://hn.algolia.com/api/v1/search_by_date?query=OpenAI%20OR%20Anthropic%20OR%20Claude%20OR%20Gemini%20OR%20Llama%20OR%20LLM%20OR%20Mistral%20OR%20DeepSeek%20OR%20AI&tags=story&numericFilters=points%3E=25&hitsPerPage=40",
        "kind": "hn",
        "category": "AI Engineering",
        "weight": 28,
    },
]

FRONTIER_LABS = [
    "openai", "anthropic", "claude", "chatgpt", "gpt-", "o1", "o3", "o4",
    "google", "deepmind", "gemini", "meta", "llama", "mistral", "deepseek",
    "qwen", "xai", "grok", "hugging face", "huggingface", "nvidia", "cohere",
]

ENGINEERING_SIGNALS = [
    "release", "launch", "announcing", "introducing", "open source", "open-source",
    "open-weight", "weights", "model", "frontier", "breakthrough", "benchmark",
    "reasoning", "agent", "agents", "coding", "api", "sdk", "mcp", "tool use",
    "multimodal", "inference", "fine-tuning", "rag", "evals", "context window",
]


def clean_html(raw: str) -> str:
    if not raw:
        return ""
    text = re.sub(r"<style[\s\S]*?</style>", " ", raw, flags=re.I)
    text = re.sub(r"<script[\s\S]*?</script>", " ", text, flags=re.I)
    text = re.sub(r"<br[^>]*>", " ", text, flags=re.I)
    text = re.sub(r"</p>", " ", text, flags=re.I)
    text = re.sub(r"<[^>]+>", "", text)
    text = html.unescape(text)
    text = " ".join(text.split())
    if len(text) > 580:
        return text[:577] + "..."
    return text


def parse_date(raw: str) -> datetime:
    if not raw:
        return datetime.now(LOCAL_TZ)
    raw = raw.strip()
    try:
        dt = datetime.fromisoformat(raw.replace("Z", "+00:00"))
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        return dt.astimezone(LOCAL_TZ)
    except Exception:
        pass
    try:
        dt = email.utils.parsedate_to_datetime(raw)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        return dt.astimezone(LOCAL_TZ)
    except Exception:
        return datetime.now(LOCAL_TZ)


def score_article(title: str, summary: str, weight: int, points=None) -> int:
    total = weight
    title_l = title.lower()
    combined = (title + " " + summary).lower()
    for kw in FRONTIER_LABS:
        if kw in combined:
            total += 20 if kw in title_l else 8
    for kw in ENGINEERING_SIGNALS:
        if kw in combined:
            total += 14 if kw in title_l else 5
    if points is not None:
        total += min(points // 8, 45)
    return total


def local_tag(tag: str) -> str:
    return tag.split("}")[-1].lower()


def fetch_source(source: dict) -> list:
    req = urllib.request.Request(source["url"], headers=HEADERS)
    with urllib.request.urlopen(req, timeout=20) as resp:
        raw_bytes = resp.read()

    kind = source["kind"]
    if kind == "hn":
        return parse_hn(raw_bytes, source)
    if kind == "stayingAhead":
        return parse_staying_ahead(raw_bytes, source)
    return parse_rss_atom(raw_bytes, source)


def parse_hn(raw_bytes: bytes, source: dict) -> list:
    data = json.loads(raw_bytes.decode("utf-8"))
    out = []
    for hit in data.get("hits", []):
        title = (hit.get("title") or "").strip()
        if not title:
            continue
        link = hit.get("url") or f"https://news.ycombinator.com/item?id={hit['objectID']}"
        domain = urllib.parse.urlparse(link).netloc.replace("www.", "") or "news.ycombinator.com"
        src_name = "Hacker News" if domain == "news.ycombinator.com" else f"HN • {domain}"
        pts = hit.get("points") or 0
        summary = clean_html(hit.get("story_text") or f"Top AI discussion on {domain} ({pts} points on Hacker News).")
        dt = parse_date(hit.get("created_at") or "")
        out.append({
            "id": f"hn-{hit['objectID']}",
            "title": title,
            "url": link,
            "sourceName": src_name,
            "sourceID": source["id"],
            "category": source["category"],
            "summary": summary,
            "publishedAt": dt.isoformat(),
            "points": pts,
            "relevanceScore": score_article(title, summary, source["weight"], pts),
        })
    return out


def parse_staying_ahead(raw_bytes: bytes, source: dict) -> list:
    data = json.loads(raw_bytes.decode("utf-8"))
    out = []
    seen = set()
    for doc in data.get("docs", []):
        dt = parse_date(doc.get("publishedDate") or doc.get("createdAt") or "")
        body = doc.get("body") or ""
        cleaned = re.sub(r"<style[\s\S]*?</style>", "", body, flags=re.I)
        matches = list(re.finditer(r'<a\b[^>]*href=["\'](https?://[^"\']+)["\'][^>]*>([\s\S]*?)</a>', cleaned, flags=re.I))
        extracted = 0
        for idx, m in enumerate(matches):
            href = m.group(1).strip()
            title = clean_html(m.group(2))
            if len(title) < 16:
                continue
            if "stayingahead.com" in href and "unsubscribe" in title.lower():
                continue
            if href in seen:
                continue
            seen.add(href)
            start = m.end()
            end = matches[idx + 1].start() if idx + 1 < len(matches) else len(cleaned)
            snippet = clean_html(cleaned[start:min(end, start + 900)])
            summary = snippet if len(snippet) >= 20 else "Featured in Vaibhav Sisinty's Staying Ahead Daily AI Updates."
            domain = urllib.parse.urlparse(href).netloc.replace("www.", "") or "stayingahead.com"
            out.append({
                "id": f"sa-{abs(hash(href))}",
                "title": title,
                "url": href,
                "sourceName": f"Staying Ahead • {domain}",
                "sourceID": source["id"],
                "category": source["category"],
                "summary": summary,
                "publishedAt": dt.isoformat(),
                "points": None,
                "relevanceScore": score_article(title, summary, source["weight"]),
            })
            extracted += 1
        if extracted == 0 and doc.get("title"):
            slug = doc.get("slug") or ""
            url = f"https://www.stayingahead.com/daily-ai-updates/{slug}" if slug else "https://www.stayingahead.com/daily-ai-updates"
            if url not in seen:
                seen.add(url)
                summary = clean_html(doc.get("excerpt") or body or "Daily AI update from Staying Ahead.")
                out.append({
                    "id": f"sa-doc-{doc['id']}",
                    "title": doc["title"].strip(),
                    "url": url,
                    "sourceName": source["name"],
                    "sourceID": source["id"],
                    "category": source["category"],
                    "summary": summary,
                    "publishedAt": dt.isoformat(),
                    "points": None,
                    "relevanceScore": score_article(doc["title"], summary, source["weight"]),
                })
    return out


def parse_rss_atom(raw_bytes: bytes, source: dict) -> list:
    root = ET.fromstring(raw_bytes)
    out = []
    for elem in root.iter():
        tag = local_tag(elem.tag)
        if tag not in ("item", "entry"):
            continue
        title = ""
        link = ""
        summary = ""
        pub = ""
        guid = ""
        for child in elem.iter():
            ctag = local_tag(child.tag)
            if ctag == "title" and not title and child.text:
                title = child.text
            elif ctag == "link":
                href = child.attrib.get("href")
                rel = child.attrib.get("rel", "alternate")
                if href and (rel == "alternate" or not link):
                    link = href
                elif child.text and child.text.strip() and not link:
                    link = child.text.strip()
            elif ctag in ("description", "summary", "content", "encoded") and child.text:
                if len(child.text) > len(summary):
                    summary = child.text
            elif ctag in ("pubdate", "published", "updated", "date") and not pub and child.text:
                pub = child.text
            elif ctag in ("guid", "id") and not guid and child.text:
                guid = child.text

        clean_title = clean_html(title)
        clean_link = link.strip()
        if not clean_title or not clean_link:
            continue
        clean_summary = clean_html(summary) or "Open exact source link to read the full update."
        dt = parse_date(pub)
        aid = f"{source['id']}-{guid or clean_link}"
        out.append({
            "id": aid,
            "title": clean_title,
            "url": clean_link,
            "sourceName": source["name"],
            "sourceID": source["id"],
            "category": source["category"],
            "summary": clean_summary,
            "publishedAt": dt.isoformat(),
            "points": None,
            "relevanceScore": score_article(clean_title, clean_summary, source["weight"]),
        })
    return out


def day_label(day_key: str, today_key: str, yesterday_key: str) -> str:
    dt = datetime.strptime(day_key, "%Y-%m-%d")
    if day_key == today_key:
        return f"Today ({dt.strftime('%b %-d')})"
    if day_key == yesterday_key:
        return f"Yesterday ({dt.strftime('%b %-d')})"
    return dt.strftime("%a, %b %-d")


def normalize_headline(title: str) -> str:
    words = [w for w in re.split(r"[^a-z0-9]+", title.lower()) if len(w) > 2]
    return " ".join(words[:6])


def main():
    os.makedirs(DOCS_DIR, exist_ok=True)
    os.makedirs(os.path.dirname(RAW_ARCHIVE_PATH), exist_ok=True)

    archive = {}
    if os.path.exists(RAW_ARCHIVE_PATH):
        try:
            with open(RAW_ARCHIVE_PATH, "r", encoding="utf-8") as f:
                for item in json.load(f):
                    archive[item["id"]] = item
        except Exception:
            pass

    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as ex:
        futures = {ex.submit(fetch_source, s): s for s in SOURCES}
        for fut in concurrent.futures.as_completed(futures):
            src = futures[fut]
            try:
                items = fut.result()
                print(f"[OK] {src['name']}: {len(items)} items")
                for item in items:
                    archive[item["id"]] = item
            except Exception as e:
                print(f"[WARN] {src['name']}: {e}")

    now_local = datetime.now(LOCAL_TZ)
    cutoff = now_local - timedelta(days=45)
    filtered_archive = []
    for item in archive.values():
        dt = parse_date(item["publishedAt"])
        if dt >= cutoff:
            filtered_archive.append(item)

    with open(RAW_ARCHIVE_PATH, "w", encoding="utf-8") as f:
        json.dump(filtered_archive, f, ensure_ascii=False, indent=2)

    by_day = {}
    for item in filtered_archive:
        dt = parse_date(item["publishedAt"])
        dk = dt.strftime("%Y-%m-%d")
        by_day.setdefault(dk, []).append(item)

    today_key = now_local.strftime("%Y-%m-%d")
    yesterday_key = (now_local - timedelta(days=1)).strftime("%Y-%m-%d")
    by_day.setdefault(today_key, [])

    days_payload = []
    for dk in sorted(by_day.keys(), reverse=True):
        day_items = sorted(
            by_day[dk],
            key=lambda x: (x["relevanceScore"], x["publishedAt"]),
            reverse=True,
        )
        seen_norm = set()
        count_by_src = {}
        top = []
        overflow = []
        for item in day_items:
            norm = normalize_headline(item["title"])
            if norm in seen_norm:
                continue
            seen_norm.add(norm)
            sid = item["sourceID"]
            if count_by_src.get(sid, 0) < 4:
                top.append(item)
                count_by_src[sid] = count_by_src.get(sid, 0) + 1
                if len(top) == 20:
                    break
            else:
                overflow.append(item)

        if len(top) < 20:
            for item in overflow:
                top.append(item)
                if len(top) == 20:
                    break

        days_payload.append({
            "key": dk,
            "label": day_label(dk, today_key, yesterday_key),
            "updatedAt": now_local.isoformat(),
            "articles": top,
        })

    with open(DAYS_JSON_PATH, "w", encoding="utf-8") as f:
        json.dump(days_payload, f, ensure_ascii=False, indent=2)

    print(f"Wrote {len(days_payload)} days to {DAYS_JSON_PATH}")


if __name__ == "__main__":
    main()
