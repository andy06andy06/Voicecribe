#!/usr/bin/env python3
"""
從 OpenCC 的 s2tw（簡體 → 繁體，台灣字形）詞典產生 Voicecribe 內建的資料檔，
用隨機字串確認轉換結果和 OpenCC 完全一致，並產生單元測試用的對照資料。

用法（需要網路安裝套件）：
    pip install opencc==1.4.2
    python3 scripts/opencc/build_s2tw.py <輸出資料檔> <輸出對照檔>

資料檔格式（App 端的轉換邏輯照這個規則實作）：
    [normalize]  單字對照，在一切之前先套用（CJK 相容表意文字 → 一般字）
    [phrases]    詞組（含單字），最長優先匹配；每個匹配的詞組自成一段
    [characters] 單字對照，用在沒有匹配到詞組的字
    [variants]   台灣字形，對每一段的轉換結果再做最長優先匹配
    每行「來源<Tab>結果」，只有來源代表結果與來源相同（仍然要參與匹配）。
"""
import os, random, subprocess, sys, tempfile
import opencc

VERSION = '1.4.2'
CLIB = os.path.join(os.path.dirname(opencc.__file__), 'clib')


def dump(name, tmp):
    """用套件附的 opencc_dict 把 .ocd2 轉成文字檔，再讀成 dict（多個結果取第一個）。"""
    out = os.path.join(tmp, name + '.txt')
    env = dict(os.environ, LD_LIBRARY_PATH=os.path.join(CLIB, 'lib64'))
    subprocess.run([os.path.join(CLIB, 'bin', 'opencc_dict'),
                    '-i', os.path.join(CLIB, 'share', 'opencc', name + '.ocd2'),
                    '-o', out, '-f', 'ocd2', '-t', 'text'], check=True, env=env)
    table = {}
    for line in open(out, encoding='utf-8'):
        line = line.rstrip('\n')
        if line:
            k, v = line.split('\t')
            table.setdefault(k, v.split(' ')[0])
    return table


def build(data_path):
    with tempfile.TemporaryDirectory() as tmp:
        normalize = dump('CJK_Compatibility_Ideographs', tmp)
        phrases = dump('STPhrases_GeneratedFromRegionalPhrases', tmp)
        phrases.update(dump('STPhrases', tmp))            # union：同樣的 key 以 STPhrases 為準
        characters = dump('STCharacters', tmp)
        tw_chars = dump('TWVariants', tmp)
        variants = dict(tw_chars)
        variants.update(dump('TWVariantsPhrases', tmp))   # short_circuit：詞組優先
    assert all(len(k) == 1 for k in normalize)
    assert all(len(k) == 1 for k in characters)
    assert all(len(k) == 1 for k in tw_chars)

    with open(data_path, 'w', encoding='utf-8', newline='\n') as f:
        f.write(f'# Voicecribe 簡轉繁（台灣字形）資料，由 OpenCC {VERSION} 的 s2tw 詞典產生，請勿手動修改。\n')
        f.write('# 產生方式：scripts/opencc/build_s2tw.py。OpenCC: https://github.com/BYVoid/OpenCC（Apache License 2.0）\n')
        # 結果與來源相同的詞組、台灣字形要保留，因為它們會擋住較短的匹配；單字與 normalize 則不需要。
        for name, table, keep_same in [('normalize', normalize, False), ('phrases', phrases, True),
                                       ('characters', characters, False), ('variants', variants, True)]:
            f.write(f'[{name}]\n')
            for k in sorted(table):
                v = table[k]
                if v != k:
                    f.write(f'{k}\t{v}\n')
                elif keep_same:
                    f.write(k + '\n')
    return list(phrases), list(characters) + list(tw_chars) + list(normalize)


class Reference:
    """和 App 端相同的轉換規則，用來和 OpenCC 比對。"""

    def __init__(self, path):
        t, cur = {}, None
        for line in open(path, encoding='utf-8'):
            line = line.rstrip('\n')
            if not line or line.startswith('#'):
                continue
            if line.startswith('['):
                cur = t.setdefault(line[1:-1], {})
                continue
            k, _, v = line.partition('\t')
            cur[k] = v or k
        self.n, self.p, self.c, self.v = t['normalize'], t['phrases'], t['characters'], t['variants']
        self.maxp, self.maxv = max(map(len, self.p)), max(map(len, self.v))

    @staticmethod
    def longest(table, maxlen, s, i):
        for n in range(min(maxlen, len(s) - i), 0, -1):
            v = table.get(s[i:i + n])
            if v is not None:
                return n, v
        return 0, None

    def variants(self, seg):
        out, i = [], 0
        while i < len(seg):
            n, v = self.longest(self.v, self.maxv, seg, i)
            out.append(v if n else seg[i])
            i += n or 1
        return ''.join(out)

    def convert(self, s):
        s = ''.join(self.n.get(ch, ch) for ch in s)
        out, run, i = [], [], 0
        while i < len(s):
            n, v = self.longest(self.p, self.maxp, s, i)
            if n:
                if run:
                    out.append(self.variants(''.join(run)))
                    run = []
                out.append(self.variants(v))
                i += n
            else:
                run.append(self.c.get(s[i], s[i]))
                i += 1
        if run:
            out.append(self.variants(''.join(run)))
        return ''.join(out)


SENTENCES = """我们今天下午三点开会，讨论一下新版本的发布计划。
这个软件的视频信息好像有点问题，你帮我看一下。
头发干了以后再出门，外面风很大。
请把这份文件发给张经理，顺便抄送给后台的同事。
我觉得这个方案还不错，但是预算可能需要再调整。
明天早上九点在会议室见，记得带笔记本电脑。
这里面的数据还没有更新，系统里显示的是上个月的。
他在台湾住了十年，后来搬到上海工作。
我想买一台新的电脑，最好是轻一点的。
麻烦你帮我确认一下这个账号的密码有没有过期。
这次的发表会准备得怎么样了？
用 Python 写一个脚本，把简体中文转换成繁体中文。
API 的回应时间太长了，我们要优化一下。
周末一起去爬山吧，天气预报说会是晴天。
这首歌的旋律很好听，歌词也写得很棒。
面条煮好了，快来吃饭。
我们公司的产品在国际市场上很有竞争力。
这个问题我已经反馈给开发团队了，他们会尽快修复。
请问最近的地铁站怎么走？
不要忘了把冰箱里的牛奶喝完，快过期了。
你可以把这个链接复制到浏览器里打开。
今天的汇率是多少？
孩子们在公园里放风筝。
我把钱存在银行里了。
这台机器的发动机需要维修。
他的头发很长，几乎到了腰部。
后天我要去医院复查。
这个程序的内存占用太高了。
我们的服务器在云端，可以随时访问。
这只猫很喜欢晒太阳。""".split('\n')


def random_text(rnd, pool):
    return ''.join(rnd.choice(pool) if rnd.random() < .6 else rnd.choice(rnd.choice(pool))
                   for _ in range(rnd.randint(1, 12)))


def main():
    if opencc_version() != VERSION:
        sys.exit(f'需要 opencc=={VERSION}，目前是 {opencc_version()}')
    data_path, golden_path = sys.argv[1], sys.argv[2]
    phrase_keys, char_keys = build(data_path)
    ref, cc = Reference(data_path), opencc.OpenCC('s2tw')
    extra = list('，。、！？abc 123') + ['Voicecribe', 'API', '黄东梁', '栋梁', '张栋梁']

    rnd = random.Random(1)
    pool = phrase_keys + char_keys + extra + ['\n']
    for _ in range(30000):
        s = random_text(rnd, pool)
        if ref.convert(s) != cc.convert(s):
            sys.exit(f'和 OpenCC 不一致：{s!r} → {ref.convert(s)!r}，OpenCC 是 {cc.convert(s)!r}')

    rnd = random.Random(7)
    pool = phrase_keys + char_keys + extra
    cases = SENTENCES + [random_text(rnd, pool) for _ in range(400)]
    with open(golden_path, 'w', encoding='utf-8', newline='\n') as f:
        f.write(f'# 用 OpenCC {VERSION} 的 s2tw 產生的對照資料：簡體<Tab>預期的繁體（台灣字形）\n')
        for c in cases:
            f.write(f'{c}\t{cc.convert(c)}\n')
    print(f'完成：30000 組隨機字串與 OpenCC 一致，對照資料 {len(cases)} 筆。')


def opencc_version():
    from importlib.metadata import version
    return version('opencc')


if __name__ == '__main__':
    main()
