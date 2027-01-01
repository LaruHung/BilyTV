"""產生 lib/utils/t2s_table.dart（繁→簡單字表）。

用法：下載 OpenCC 的 data/dictionary/TSCharacters.txt 放在目前目錄，執行
    python3 tool/gen_t2s.py
一對多的字取第一個候選；只收 BMP 字元（Dart 端逐 code unit 二分搜尋）。
"""
m = {}
for line in open('TSCharacters.txt', encoding='utf-8'):
    if line.startswith('#') or not line.strip():
        continue
    k, v = line.rstrip('\n').split('\t')
    v = v.split(' ')[0]
    if len(k) == 1 and len(v) == 1 and ord(k) < 0x10000 and ord(v) < 0x10000 and k != v:
        m[k] = v
keys = sorted(m)
ks = ''.join(keys)
vs = ''.join(m[k] for k in keys)
out = '''// 繁體 → 簡體 單字對照表（送出搜尋與取得搜尋建議前使用）。
// 由 OpenCC 的 TSCharacters.txt 產生（Apache License 2.0，https://github.com/BYVoid/OpenCC），
// 一對多的字取第一個候選；只收 BMP 字元。產生器：tool/gen_t2s.py
// ignore_for_file: lines_longer_than_80_chars

const String kT2sKeys = '%s';
const String kT2sValues = '%s';
''' % (ks, vs)
open('lib/utils/t2s_table.dart', 'w', encoding='utf-8').write(out)
print(len(m), 'entries')
