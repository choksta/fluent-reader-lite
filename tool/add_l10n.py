import json, os, glob

# key -> (english, chinese)
NEW = {
    "localRss": ("Local RSS (no sign-up)", "本地 RSS（无需注册）"),
    "addSource": ("Add source", "添加订阅源"),
    "sourceUrl": ("RSS / RSSHub URL", "RSS / RSSHub 地址"),
    "urlHint": ("e.g. https://rsshub.app/... or https://example.com/feed.xml",
                "例如 https://rsshub.app/... 或 https://example.com/feed.xml"),
    "invalidFeedUrl": ("Invalid URL or unreachable feed", "地址无效或无法读取订阅源"),
    "fetchingFeed": ("Fetching feed...", "正在读取订阅源..."),
    "sourceExists": ("This source is already subscribed", "该订阅源已添加"),
    "deleteSource": ("Delete source", "删除订阅源"),
    "deleteSourceConfirm": ("Delete this source and all its articles?",
                            "删除该订阅源及其全部文章？"),
    "noSources": ("No sources yet. Tap + to add an RSS or RSSHub URL.",
                  "还没有订阅源。点右上角 + 添加 RSS 或 RSSHub 地址。"),
    "sourceAdded": ("Source added", "订阅源已添加"),
    "switchToCloud": ("Use cloud service", "使用云服务"),
    "backToLocal": ("Use local RSS (no sign-up)", "使用本地 RSS（无需注册）"),
    "cloudServices": ("Cloud services (optional)", "云服务（可选）"),
    "localRssHint": ("Add any RSS or RSSHub URL directly. No account needed.",
                     "直接填写 RSS 或 RSSHub 地址即可订阅，无需注册账号。"),
    "serviceMode": ("Reading mode", "阅读模式"),
    "nameOptional": ("Name (optional)", "名称（可选）"),
    "fetchingTitle": ("Fetching title...", "正在获取标题..."),
}

for path in glob.glob("lib/l10n/intl_*.arb"):
    with open(path, encoding="utf-8") as f:
        data = json.load(f)
    is_zh = "zh" in os.path.basename(path)
    changed = False
    for key, (en, zh) in NEW.items():
        if key not in data:
            data[key] = zh if is_zh else en
            changed = True
    if changed:
        with open(path, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=2)
            f.write("\n")
        print("updated", path)
