"""聲音標記：拿使用者念過的短句，在整句錄音裡找關鍵字，再標出逐字稿裡對應的字。
例：【和平｜可能是：何坪】說這週的進度有點落後"""
import difflib
import re
import wave
import numpy as np
import onnxruntime as ort
from pypinyin import lazy_pinyin
from scipy.spatial.distance import cdist

RATE, WIN, HOP, NFFT = 16000, 400, 160, 512
FRAME = .02  # 每格 20 ms
# 兩句除了關鍵字之外沒有相同的音，關鍵字放中間（放句首時切不準）
CARRIERS = ("剛才有人提到{}的事情", "我想先問一下{}好不好")
SAME = (.95, 1.0, 1.05)  # 兩格距離低於這個值算同一個音；嚴格的切不出來才放寬
HIT = .95    # 樣本和句子的平均距離低於這個值就算找到；看過一個真人、一個合成聲音後訂的


def _mel_bank(n=40):
    mel = lambda f: 2595 * np.log10(1 + f / 700)
    hz = 700 * (10 ** (np.linspace(mel(60), mel(7600), n + 2) / 2595) - 1)
    freq = np.arange(NFFT // 2 + 1) * RATE / NFFT
    return np.array([np.clip(np.minimum((freq - a) / (b - a), (c - freq) / (c - b)), 0, None)
                     for a, b, c in zip(hz, hz[1:], hz[2:])])


BANK = _mel_bank()


def read(path):
    with wave.open(str(path)) as w:
        return np.frombuffer(w.readframes(w.getnframes()), np.int16) / 32768


def speaking(x):
    """每 10 ms 是不是在說話：比整句最大聲小 30 dB 以上就不算。"""
    frames = np.lib.stride_tricks.sliding_window_view(x.astype(float), WIN)[::HOP]
    level = (np.abs(np.fft.rfft(frames * np.hamming(WIN), NFFT)) ** 2 @ BANK.T).sum(1)
    return level > level.max() * 1e-3


class Model:
    def __init__(self, path):
        options = ort.SessionOptions()
        options.intra_op_num_threads = 4
        self.session = ort.InferenceSession(str(path), options, providers=["CPUExecutionProvider"])

    def __call__(self, x):
        x = x.astype(np.float32)
        return self.session.run(None, {"x": ((x - x.mean()) / (x.std() + 1e-7))[None]})[0][0]


def unit(raw, mean):
    d = raw - mean
    return d / np.linalg.norm(d, axis=1, keepdims=True)


def speech_only(x, pad=.1):
    """去掉頭尾的安靜和按鍵聲，回傳 (聲音, 去掉的開頭秒數)。安靜片段會拉偏特徵的平均，讓比對失準。"""
    on = np.where(speaking(x))[0]
    runs = np.split(on, np.where(np.diff(on) > 25)[0] + 1)  # 停頓不到 0.25 秒算同一段
    runs = [r for r in runs if len(r) >= 8] or runs          # 不到 0.08 秒的多半是按鍵聲
    a, b = max(0, int((runs[0][0] * .01 - pad) * 16000)), int((runs[-1][-1] * .01 + pad) * 16000)
    return x[a:b], a / 16000


def speech_range(x):
    """說話的起訖（格）。"""
    on = np.where(speaking(x))[0]
    return on[0] / 2, on[-1] / 2


def expected(span, text, word):
    """依字數比例估計關鍵字在短句裡的位置（格）。"""
    i, (a, b) = text.index(word), span
    return a + (b - a) * i / len(text), a + (b - a) * (i + len(word)) / len(text)


def common(f, g, at_f, at_g):
    """兩句裡的關鍵字，回傳各自的 (起, 迄) 格；切不出合理長度（0.12 到 2.5 秒）就回傳 None。"""
    for same in SAME:
        found = longest(f, g, at_f, at_g, same)
        if found and all(.12 <= (b - a) * FRAME <= 2.5 for a, b in found):
            return found
    return None


def longest(f, g, at_f, at_g, same, slack=20):
    """兩句在預估位置附近最長又最像的共同片段。"""
    i0, i1 = max(0, int(at_f[0] - slack)), int(at_f[1] + slack)
    j0, j1 = max(0, int(at_g[0] - slack)), int(at_g[1] + slack)
    gain = same - cdist(f[i0:i1], g[j0:j1])
    n, m = gain.shape
    total, start = np.zeros((n + 1, m + 1)), np.zeros((n + 1, m + 1, 2), int)
    best, where = 0, None
    for i in range(1, n + 1):
        for j in range(1, m + 1):
            v, (p, q) = max(((total[i-1, j-1], (i-1, j-1)), (total[i-1, j] - .1, (i-1, j)), (total[i, j-1] - .1, (i, j-1))), key=lambda o: o[0])
            origin = start[p, q] if v > 0 else (i - 1, j - 1)
            h = max(v, 0) + gain[i-1, j-1]
            if h > 0:
                total[i, j], start[i, j] = h, origin
                if h > best:
                    best, where = h, (origin[0], i, origin[1], j)
    if where is None:
        return None
    a, b, c, d = (int(v) for v in where)
    return (i0 + a, i0 + b), (j0 + c, j0 + d)


def scan(sample, utterance):
    """樣本在整句中最像的位置：(平均距離, 起點, 終點)，越小越像。語速可差 0.5 到 2 倍。"""
    cost = cdist(sample, utterance)
    n, m = cost.shape
    if m < 3:
        return np.inf, 0, 0
    inf = np.full(m, np.inf)
    prev, start = cost[0].copy(), np.arange(m)
    prev2, start2 = inf, start
    shift = lambda a, k, fill: np.r_[np.full(k, fill), a[:-k]]
    for i in range(1, n):
        options = np.array([shift(prev, 1, np.inf), shift(prev, 2, np.inf), shift(prev2, 1, np.inf) + cost[i - 1]])
        origins = np.array([shift(start, 1, 0), shift(start, 2, 0), shift(start2, 1, 0)])
        pick = options.argmin(0)
        cols = np.arange(m)
        prev2, start2 = prev, start
        prev, start = options[pick, cols] + cost[i], origins[pick, cols]
    end = int(prev.argmin())
    return prev[end] / n, int(start[end]), end


def closest(samples, f):
    """樣本在整句中最像的位置：(距離, 起, 迄)。"""
    return min((scan(s, f) for s in samples), key=lambda r: r[0])


def alike(a, b):
    """讀音相似度，0 到 1，不看聲調。"""
    return difflib.SequenceMatcher(None, " ".join(lazy_pinyin(a)), " ".join(lazy_pinyin(b))).ratio()


def spell(text, word, forms, middle):
    """詞在逐字稿裡被寫成哪幾個字：讀音最像，並靠近聲音的位置（middle 是 0 到 1）。回傳 (起, 迄, 相似度)。
    forms 是語音辨識把短句裡的關鍵字寫成什麼，讀音不規則的詞（英文）靠它。"""
    best = (-1, 0, 0, 0)
    for target in {word, *forms}:
        for a in range(len(text) - len(target) + 1):
            b = a + len(target)
            if re.search(r"[\s，。？！、,.?!]", text[a:b].strip()) or text[a:b] != text[a:b].strip():
                continue
            same = 1 if text[a:b].lower() == target.lower() else alike(text[a:b], target)
            best = max(best, (same - .04 * max(0, abs((a + b) / 2 - middle * len(text)) - 1), a, b, same))
    return best[1:]


def mark(text, found, forms):
    """found: [(詞, 位置 0 到 1, 距離)]；forms: {字典裡每個詞: 常被寫成什麼}。回傳 (加了標記的逐字稿, [每個命中的說明])。"""
    right = [m.span() for w in {*forms, *(x[0] for x in found)} for m in re.finditer(re.escape(w), text)]  # 已經寫成字典裡的詞，不標
    spots, notes = {}, []
    for word, middle, distance in sorted(found, key=lambda x: x[2]):
        a, b, same = spell(text, word, forms.get(word, ()), middle)
        note = {"word": word, "distance": round(float(distance), 3), "text": text[a:b], "start": a, "end": b}
        if text[a:b] == word:
            note["state"] = "already"
        elif same < .5:
            note["state"] = "unplaced"
        elif any(a < q and p < b for p, q in right):
            note["state"] = "unplaced"
        else:
            note["state"] = "marked"
            # 聲音只給一個位置；同一個寫法、或短句裡出現過的寫法都要標，否則「陳實這個人一向很誠實」只標到誠實
            for m in re.finditer("|".join(map(re.escape, sorted({text[a:b], *forms.get(word, ())}, key=len, reverse=True))), text):
                if any(m.start() < q and p < m.end() for p, q in right):
                    continue
                at = next((k for k in spots if m.start() < k[1] and k[0] < m.end()), m.span())  # 重疊時合併到比較像的那一個
                if word not in spots.setdefault(at, []):
                    spots[at].append(word)
        notes.append(note)
    out = text
    for (a, b), words in sorted(spots.items(), reverse=True):
        out = f"{out[:a]}【{out[a:b]}｜可能是：{'、'.join(words)}】{out[b:]}"
    return out, notes


def heard(ref, text, word):
    """參考句裡的 word 在轉寫結果中對應到哪些字（編輯距離對齊，取左右鄰字之間的全部內容）。"""
    n, m = len(ref), len(text)
    d = np.zeros((n + 1, m + 1), int)
    d[:, 0], d[0] = np.arange(n + 1), np.arange(m + 1)
    for i in range(1, n + 1):
        for j in range(1, m + 1):
            d[i, j] = min(d[i-1, j-1] + (ref[i-1] != text[j-1]), d[i-1, j] + 1, d[i, j-1] + 1)
    at, i, j = {}, n, m
    while i and j:
        if d[i, j] == d[i-1, j-1] + (ref[i-1] != text[j-1]):
            i, j = i - 1, j - 1
            at[i] = j
        elif d[i, j] == d[i-1, j] + 1:
            i -= 1
        else:
            j -= 1
    a = ref.index(word)
    left = max((at[k] + 1 for k in at if k < a), default=0)
    right = min((at[k] for k in at if k >= a + len(word)), default=m)
    return text[left:right]


def mark_prompt(prompt):
    """接在字典指示後面。整份字典也要給，聲音漏掉的詞才有機會改回來。"""
    return prompt + ("\n\n逐字稿裡的【原字｜可能是：詞】是聲音比對加上的標記。語音辨識常把使用者的專有名詞聽錯，寫成發音相近的「原字」；"
                     "「可能是」後面是使用者自己加入字典的詞，而且聲音和使用者錄過的樣本很像，最像的排在最前面。"
                     "請把標記換成那個詞，只有在原字是一般詞語、放在這句話裡意思很通順時，才保留原字。"
                     "每個標記分開判斷：同一句可能同時有那個詞和讀音相近的一般詞。輸出時去掉標記符號。")


def unmark(text):
    """模型忘了去掉標記時，保留原字。"""
    return re.sub(r"【([^【】｜]*)｜[^【】]*】", r"\1", text)


if __name__ == "__main__":
    assert mark("每兩週有一次歌迷討論論文", [("個咪", .55, .7)], {})[0] == "每兩週有一次【歌迷｜可能是：個咪】討論論文"
    assert mark("我用千問翻譯", [("Qwen", .4, .7)], {"Qwen": ["千問"]})[0] == "我用【千問｜可能是：Qwen】翻譯"
    assert mark("何森科技變多,何森科技", [("禾森科技", .9, .7)], {})[0].count("可能是：禾森科技") == 2
    assert mark("陳實這個人一向很誠實", [("程實", .9, .7)], {"程實": ["陳實"]})[0].count("可能是：程實") == 2
    assert mark("我找陳靜有急事", [("何坪", .4, .9)], {"陳靜": ["陳靜"], "何坪": ["和平"]})[0] == "我找陳靜有急事"
    assert mark("昨天何坪沒來", [("何坪", .5, .7)], {})[1][0]["state"] == "already"
    assert unmark("一次【歌迷｜可能是：個咪】討論") == "一次歌迷討論"
    print("ok")
