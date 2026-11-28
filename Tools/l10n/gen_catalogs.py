# Builds the String Catalogs from the compiler's extracted strings (.stringsdata) plus the hand-written translations.
# usage: python3 -I gen_catalogs.py <derived-data-intermediates>/Plume.build/Debug-xrsimulator <repo>
import glob, json, os, re, sys

here = os.path.dirname(os.path.abspath(__file__))
ns = {}
exec(open(os.path.join(here, "trans_ui.py")).read(), ns)
exec(open(os.path.join(here, "trans_more.py")).read(), ns)
exec(open(os.path.join(here, "trans_stylus.py")).read(), ns)
T, P, M, INFO, WO = ns["T"], ns["P"], ns["M"], ns["INFO"], ns["WIDGET_OVERRIDES"]
LANGS = ["ja", "de", "fr", "zh-Hans", "ko", "es"]
build, repo = sys.argv[1], sys.argv[2]

SPEC = re.compile(r"%(?:\d+\$)?(lld|ld|d|@|f|\.\d+f)")


def specs(s):
    return sorted(SPEC.findall(s))


def unit(v):
    return {"stringUnit": {"state": "translated", "value": v}}


def extracted(target):
    keys = {}
    for f in glob.glob(os.path.join(build, target + ".build/Objects-normal/arm64/*.stringsdata")):
        d = json.load(open(f))
        for table, items in d.get("tables", {}).items():
            if table != "Localizable":
                sys.exit(f"unexpected table {table} in {f}")
            for it in items:
                keys.setdefault(it["key"], it.get("comment") or "")
    return keys


problems = []


def entry(key, overrides=None, manual=False):
    e = {}
    if manual:
        e["extractionState"] = "manual"
    loc = {}
    if key in P:
        p = P[key]
        multi = len(SPEC.findall(key)) > 1
        for lang in ["en"] + LANGS:
            forms = p[lang]
            if multi:
                # One plural argument among several: a substitution for the count (argument 2).
                def sub(v):
                    return v.replace("%2$lld", "%arg")
                prefix = forms["other"].split("%2$lld")[0]
                suffix_forms = {k: sub(v)[len(prefix):] for k, v in forms.items()}
                loc[lang] = {
                    "stringUnit": {"state": "translated", "value": prefix + "%#@count@"},
                    "substitutions": {"count": {"argNum": 2, "formatSpecifier": "lld",
                                                "variations": {"plural": {k: unit(v) for k, v in suffix_forms.items()}}}},
                }
            else:
                loc[lang] = {"variations": {"plural": {k: unit(v) for k, v in forms.items()}}}
    else:
        row = (overrides or {}).get(key) or T.get(key) or M.get(key)
        if row is None:
            problems.append(f"no translation: {key!r}")
            return None
        for lang, v in zip(LANGS, row):
            if specs(v) != specs(key):
                problems.append(f"format mismatch {lang}: {key!r} -> {v!r}")
            loc[lang] = unit(v)
    e["localizations"] = loc
    return e


def write(path, strings):
    doc = {"sourceLanguage": "en", "strings": strings, "version": "1.0"}
    text = json.dumps(doc, ensure_ascii=False, indent=2, sort_keys=True, separators=(",", " : "))
    open(path, "w").write(text + "\n")
    print(f"wrote {path}: {len(strings)} keys")


# App
app = {}
for key in extracted("Plume"):
    e = entry(key)
    if e: app[key] = e
for key in M:
    if key not in app:
        e = entry(key, manual=True)
        if e: app[key] = e
# Widget
widget = {}
for key in extracted("PlumeWidgets"):
    e = entry(key, overrides=WO)
    if e: widget[key] = e
# Info.plist
info = {}
for key, row in INFO.items():
    info[key] = {"extractionState": "manual",
                 "localizations": {lang: unit(v) for lang, v in zip(["en"] + LANGS, row)}}

if problems:
    print("\n".join(problems))
    sys.exit(1)
write(os.path.join(repo, "App/Plume/Localizable.xcstrings"), app)
write(os.path.join(repo, "App/PlumeWidgets/Localizable.xcstrings"), widget)
write(os.path.join(repo, "App/Plume/InfoPlist.xcstrings"), info)
