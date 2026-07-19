import re
import urllib.request

voice = urllib.request.urlopen("http://81.69.249.166:8080/voice.js", timeout=15).read().decode("utf-8")
html = urllib.request.urlopen("http://81.69.249.166:8080/index.html", timeout=15).read().decode("utf-8")
ver = urllib.request.urlopen("http://81.69.249.166:8080/version.json", timeout=15).read().decode("utf-8")

checks = {
    "voice short fold": "speak('弃牌')" in voice,
    "voice short call": "speak('跟注')" in voice,
    "voice short win": "speak('获胜'" in voice,
    "voice prop 丢了": "丢了" in voice,
    "voice no who，弃牌": not re.search(r"\$\{who\}，弃牌", voice),
    "html short fold": "speak('弃牌')" in html,
    "html prop 丢了": "丢了" in html,
    "version 1.4.8": '"versionName":  "1.4.8"' in ver or '"versionName":"1.4.8"' in ver or '"versionName": "1.4.8"' in ver,
    "versionCode 16": "16" in ver,
}
for k, v in checks.items():
    print(("OK" if v else "FAIL"), k)
print("ALL_OK" if all(checks.values()) else "SOME_FAIL")
