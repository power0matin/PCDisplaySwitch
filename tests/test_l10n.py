import json, re, pathlib, hashlib
R = pathlib.Path(__file__).parent.parent
read = lambda p: (R / p).read_text(encoding="utf-8-sig")
a, b = (json.loads(read(f"locales/{c}.json")) for c in ("en-US", "fa-IR"))
ph = lambda d: {k: sorted(re.findall(r"\{\w+\}", v)) for k, v in d.items()}
assert ph(a) == ph(b) and all(a.values()) and all(b.values())
main = read("PCDisplaySwitch.ps1")
assert all(k in a for k in re.findall(r"Get-LocalizedText '([^']+)'", main))
assert main.index("Get-LanguageState $ConfigPath") < main.index("Copy-Item -LiteralPath $legacyFile")
assert main.index("Initialize-Localization $PSScriptRoot") < main.index("$Window = [Windows.Markup.XamlReader]")
assert "UiLanguage = 'fa-IR'" in main
for n in ("PCDisplaySwitch.Localization.ps1", "locales\\en-US.json", "locales\\fa-IR.json"):
    assert n in read("Install-PCDisplaySwitch.ps1")
print("static checks passed")
