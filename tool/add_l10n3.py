import json, os, glob

NEW = {
    "blockKeywords": ("Blocked keywords", "屏蔽关键词"),
    "blockKeywordsHint": ("New articles whose title or summary matches any keyword (regex supported) are marked read automatically. They stay searchable but leave the unread flow.",
                          "标题或摘要命中任一关键词（支持正则）的新文章会自动标记为已读，仍可搜索，但不再出现在未读流中。"),
    "addKeyword": ("Add keyword", "添加关键词"),
    "filtering": ("Filtering", "过滤"),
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
