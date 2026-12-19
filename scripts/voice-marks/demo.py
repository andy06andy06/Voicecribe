"""給測試者用的介面：沒有關鍵字 → 加關鍵字（念兩個短句）→ 標記 → 修正成果，逐階段比較。
用法：python demo.py <轉寫端點完整網址> <文字模型伺服器位址>，然後開 http://127.0.0.1:8766
錄音和結果存在 data/testers/<代號>/；錄音會送到轉寫端點，文字會送到文字模型。"""
import base64, difflib, io, json, re, shutil, sys, threading, wave
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import numpy as np
import opencc
import requests
from voice_marks import CARRIERS, FRAME, HIT, Model, closest, common, expected, heard, mark, mark_prompt, read, speech_only, speech_range, unit, unmark

HERE = Path(__file__).parent
DATA = HERE / "data"
ROOT, MAX_BYTES = DATA / "testers", 3_000_000
BASE = (HERE / "polish_prompt.txt").read_text(encoding="utf-8")
# 模擬用久了的字典：關鍵字混進 200 個別的詞（虛構詞，沒有聲音樣本）
MANY = (HERE / "many_words.txt").read_text(encoding="utf-8").split()
lock, cache = threading.Lock(), {}


plain = lambda s: re.sub(r"\W", "", s)


class Problem(Exception):
    """要直接顯示給測試者看的訊息。"""


def transcribe(body):
    try:
        r = requests.post(STT, timeout=60, files={"file": ("audio.wav", body, "audio/wav")},
                          data={"model": "cohere", "response_format": "json", "transcript_mode": "clean"})
        r.raise_for_status()
        return to_traditional.convert(r.json()["text"].strip())
    except (requests.RequestException, KeyError, ValueError):
        raise Problem("轉文字伺服器沒有回應，這段沒有存檔，請再錄一次。")


class Tester:
    def __init__(self, code):
        if not re.fullmatch(r"[\w-]{1,20}", code or ""):
            raise Problem("代號只能用文字、數字、底線和減號，最多 20 個字。")
        self.dir = ROOT / code
        self.file = self.dir / "session.json"
        self.data = json.loads(self.file.read_text(encoding="utf-8")) if self.file.exists() else {"next": 1, "sentences": [], "words": []}

    def save(self):
        self.dir.mkdir(parents=True, exist_ok=True)
        temp = self.file.with_suffix(".tmp")
        temp.write_text(json.dumps(self.data, ensure_ascii=False, indent=1), encoding="utf-8")
        temp.replace(self.file)

    def clip(self, name):
        return self.dir / f"{name}.wav"

    def store(self, body):
        name = f"r{self.data['next']}"
        self.data["next"] += 1
        self.dir.mkdir(parents=True, exist_ok=True)
        self.clip(name).write_bytes(body)
        return name

    def drop(self, *names):
        for n in filter(None, names):
            self.clip(n).unlink(missing_ok=True)

    def raw(self, name):
        key = str(self.clip(name))
        if key not in cache:
            x, offset = speech_only(read(self.clip(name)))
            cache[key] = model(x), offset, speech_range(x)
        return cache[key][0]

    def timing(self, name):
        """(去掉的開頭秒數, 說話起訖格)。"""
        self.raw(name)
        return cache[str(self.clip(name))][1:]

    def mean(self):
        """這位測試者所有錄音的平均，用來抵掉個人音色和麥克風的差別。"""
        names = [c for w in self.data["words"] for c in w["clips"] if c] + [s["id"] for s in self.data["sentences"]]
        return np.concatenate([self.raw(n) for n in names]).mean(0)

    def ready(self):
        return [w for w in self.data["words"] if w.get("cut")]

    def add_sentence(self, text, body):
        text = text.strip()
        if not 4 <= len(plain(text)) <= 40:
            raise Problem("句子請寫 4 到 40 個字。")
        stt = transcribe(body)
        self.data["sentences"].append({"id": self.store(body), "text": text, "stt": stt, "out": {}})

    def add_carrier(self, word, k, body):
        word = word.strip()
        if not 2 <= len(word) <= 12 or plain(word) != word:
            raise Problem("關鍵字請寫 2 到 12 個字，不要有空格或標點。")
        item = next((w for w in self.data["words"] if w["word"] == word), None)
        stt = transcribe(body)
        if difflib.SequenceMatcher(None, CARRIERS[k].format(""), plain(stt)).ratio() < .5:
            raise Problem(f"聽到的是「{stt}」，和畫面上的短句差太多，請再錄一次。")
        name = self.store(body)
        if item is None:
            item = {"word": word, "clips": [None, None], "stt": [None, None]}
            self.data["words"].append(item)
        self.drop(item["clips"][k])
        item["clips"][k], item["stt"][k] = name, stt
        item.pop("cut", None)
        item.pop("seconds", None)
        for s in self.data["sentences"]:  # 關鍵字變了，舊的比較結果不能再用
            s["out"] = {key: v for key, v in s["out"].items() if key == "none"}
            s.pop("marked", None)
        if all(item["clips"]):
            self.cut(item)

    def cut(self, item):
        mean, texts = self.mean(), [c.format(item["word"]) for c in CARRIERS]
        f = [unit(self.raw(c), mean) for c in item["clips"]]
        at = [expected(self.timing(c)[1], t, item["word"]) for c, t in zip(item["clips"], texts)]
        found = common(*f, *at)
        if not found:
            self.drop(*item["clips"])
            item["clips"], item["stt"] = [None, None], [None, None]
            raise Problem(f"兩句裡找不到相同的「{item['word']}」，請兩句都重錄，照著畫面上的字念。")
        item["cut"] = [[a, b] for a, b in found]
        item["seconds"] = [[round(self.timing(c)[0] + v * FRAME, 2) for v in ab] for c, ab in zip(item["clips"], found)]
        item["forms"] = sorted({heard(t, plain(s), item["word"]) for t, s in zip(texts, item["stt"])} - {""})

    def mark(self, s):
        mean = self.mean()
        f, found, spans = unit(self.raw(s["id"]), mean), [], {}
        offset, (on, off) = self.timing(s["id"])
        for w in self.ready():
            d, a, b = closest([unit(self.raw(c), mean)[p:q] for c, (p, q) in zip(w["clips"], w["cut"])], f)
            if d < HIT:
                found.append((w["word"], ((a + b) / 2 - on) / (off - on), d))
                spans[w["word"]] = [round(offset + a * FRAME, 2), round(offset + (b + 1) * FRAME, 2)]
        s["marked"], s["notes"] = mark(s["stt"], found, {w["word"]: w["forms"] for w in self.ready()})
        for n in s["notes"]:
            n["seconds"] = spans[n["word"]]


def traditional(text, words):
    """簡轉繁，但字典裡的詞照原樣；不然改對的「余溫」會變成「餘溫」。"""
    if not words:
        return to_traditional.convert(text)
    parts = re.split("(" + "|".join(map(re.escape, sorted(words, key=len, reverse=True))) + ")", text)
    return "".join(p if i % 2 else to_traditional.convert(p) for i, p in enumerate(parts))


def hint_prompt(base, words):
    return (f"{base}\n\n這段話裡可能提到以下專有名詞：{'、'.join(words)}。語音辨識常把它們聽錯，寫成發音相近的其他字。"
            "如果某個地方的發音和其中一個詞相近，而且依上下文應該是這個詞，就改成這個寫法；"
            "上下文說得通的一般詞語不要改。這些詞也可能都沒有出現。") if words else base


def polish(url, system, text):
    """和 App 相同：15 秒逾時，失敗就用原文。"""
    try:
        r = requests.post(url.rstrip("/") + "/v1/chat/completions", timeout=15, json={"model": "qwen4", "stream": False, "messages": [
            {"role": "system", "content": system}, {"role": "user", "content": f"<transcript>\n{text}\n</transcript>"}]})
        r.raise_for_status()
        out = r.json()["choices"][0]["message"]["content"].strip()
        return re.sub(r"^<transcript>|</transcript>$", "", out).strip() or text, False
    except requests.RequestException:
        return text, True


def listed(words, stage):
    mine = [w["word"] for w in words]
    return sorted({*mine, *MANY}) if stage.endswith("200") else mine


def prepare(code, sentence, stage):
    """在鎖裡準備好要送的內容；送給文字模型時不占著鎖。"""
    t = Tester(code)
    s = next((x for x in t.data["sentences"] if x["id"] == sentence), None)
    if s is None:
        raise Problem("找不到這個句子，請重新整理頁面。")
    if stage.startswith("mark"):
        t.mark(s)
        t.save()
    system = BASE if stage == "none" else hint_prompt(BASE, listed(t.ready(), stage))
    if stage.startswith("mark") and s["marked"] != s["stt"]:
        return mark_prompt(system), s["marked"], t.ready()
    return system, s["stt"], t.ready()


def act(q):
    code, action = q.get("code"), q.get("action")
    if action == "run":
        sentence, stage = q["id"], q["stage"]
        if stage not in ("none", "dict", "mark", "dict200", "mark200"):
            raise Problem("不明的階段。")
        with lock:
            system, text, words = prepare(code, sentence, stage)
        out, failed = polish(LLM, system, text)
        with lock:
            t = Tester(code)
            s = next((x for x in t.data["sentences"] if x["id"] == sentence), None)
            if s and t.ready() == words:  # 等待期間關鍵字沒有變才存
                names = listed(words, stage)
                text = traditional(unmark(out), names)
                # extra：多出沒念到的詞
                s["out"][stage] = {"text": text, "failed": failed, "extra": any(w in text and w not in s["text"] and w not in s["stt"] for w in names)}
                t.save()
            return t.data
    body = base64.b64decode(q["wav"]) if q.get("wav") else None
    if body is not None:
        try:
            with wave.open(io.BytesIO(body)) as w:
                ok = (w.getframerate(), w.getnchannels(), w.getsampwidth()) == (16000, 1, 2) and w.getnframes() >= 6400
        except (wave.Error, EOFError):
            ok = False
        if not ok:
            raise Problem("錄音格式不對或太短，請重錄。")
    with lock:
        t = Tester(code)
        if action == "sentence" and body:
            t.add_sentence(q["text"], body)
        elif action == "carrier" and body and q.get("k") in (0, 1):
            try:
                t.add_carrier(q["word"], q["k"], body)
            finally:
                t.save()
        elif action == "delete_sentence":
            t.data["sentences"] = [s for s in t.data["sentences"] if s["id"] != q["id"]]
            t.clip(re.sub(r"\W", "", q["id"])).unlink(missing_ok=True)
        elif action == "delete_word":
            for w in t.data["words"]:
                if w["word"] == q["word"]:
                    t.drop(*w["clips"])
            t.data["words"] = [w for w in t.data["words"] if w["word"] != q["word"]]
            for s in t.data["sentences"]:
                s["out"] = {k: v for k, v in s["out"].items() if k == "none"}
                s.pop("marked", None)
        elif action == "wipe":
            shutil.rmtree(t.dir, ignore_errors=True)
            return {"next": 1, "sentences": [], "words": []}
        elif action != "state":
            raise Problem("不明的動作。")
        if action != "state":
            t.save()
        return t.data


class Handler(BaseHTTPRequestHandler):
    def reply(self, status, body, kind="application/json"):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/":
            page = (HERE / "demo.html").read_text(encoding="utf-8").replace("/*CARRIERS*/", json.dumps(CARRIERS, ensure_ascii=False))
            return self.reply(200, page.encode(), "text/html; charset=utf-8")
        self.reply(404, b"{}")

    def do_POST(self):
        size = int(self.headers.get("Content-Length") or 0)
        # 只收本頁送來的 JSON，別的網站沒辦法跨站觸發
        if self.headers.get("Host") not in HOSTS or self.headers.get_content_type() != "application/json" or not 0 < size <= MAX_BYTES * 4 // 3 + 4096:
            return self.reply(400, b"{}")
        try:
            q = json.loads(self.rfile.read(size))
            if q.get("action") == "audio":
                path = Tester(q.get("code")).clip(re.sub(r"\W", "", q["id"]))
                return self.reply(200, path.read_bytes(), "audio/wav") if path.exists() else self.reply(404, b"{}")
            result = act(q)
            self.reply(200, json.dumps(result, ensure_ascii=False).encode())
        except Problem as e:
            self.reply(422, json.dumps({"error": str(e)}, ensure_ascii=False).encode())
        except (KeyError, ValueError, TypeError, AttributeError) as e:
            print("錯誤", repr(e), file=sys.stderr, flush=True)
            self.reply(400, json.dumps({"error": "資料有誤，請重新整理頁面再試。"}, ensure_ascii=False).encode())

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    STT, LLM = sys.argv[1:3]
    PORT = int(sys.argv[3]) if len(sys.argv) > 3 else 8766
    HOSTS = {f"127.0.0.1:{PORT}", f"localhost:{PORT}"}
    to_traditional, model = opencc.OpenCC("s2tw"), Model(DATA / "hubert8-int8.onnx")
    print(f"http://127.0.0.1:{PORT}", flush=True)
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
