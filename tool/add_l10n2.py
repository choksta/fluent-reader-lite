import json, os, glob

NEW = {
    "refreshInterval": ("Refresh interval", "刷新间隔"),
    "everySync": ("Every sync", "每次同步"),
    "minutesShort": ("$n min", "$n 分钟"),
    "importOpml": ("Import OPML", "导入 OPML"),
    "exportOpml": ("Export OPML", "导出 OPML"),
    "opml": ("OPML", "OPML"),
    "importing": ("Importing...", "正在导入..."),
    "importSuccess": ("Imported $n sources", "已导入 $n 个订阅源"),
    "importFailure": ("Cannot import OPML", "无法导入 OPML"),
    "exportFailure": ("Cannot export OPML", "无法导出 OPML"),
    "opmlHint": ("Choose an .opml file from another reader to migrate your subscriptions.",
                 "从其他阅读器导出的 .opml 文件导入，即可迁移订阅源。"),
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
