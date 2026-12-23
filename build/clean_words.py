"""Removes offensive words from the word lists in src/.

The list is not written anywhere as words: src/HebFix.ps1 holds one-way hashes (RudeStemHashes, RudeExactHashes),
and this script reads them from there.

Usage: python3 build/clean_words.py   (rewrites src/he-freq*.txt and src/he-pairs.txt.gz; safe to run again)
"""
import gzip, os, re

SRC = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'src')
NOTE = '# Modified: offensive words were removed (build/clean_words.py).'
PREFIXES = 'ובהלשכמ'
FINALS, NON_FINALS = 'ךםןףץ', 'כמנפצ'


def _hashes(name):
    with open(os.path.join(SRC, 'HebFix.ps1'), encoding='utf-8-sig') as f:
        m = re.search(r'const string %s =\s*((?:"[^"]*"\s*\+?\s*)+);' % name, f.read())
    return set(int(x, 16) for x in ''.join(re.findall(r'"([^"]*)"', m.group(1))).split())


STEMS, EXACT = _hashes('RudeStemHashes'), _hashes('RudeExactHashes')


def _hash(w):
    """32-bit FNV-1a over UTF-16 code units, as in Hash() in src/HebFix.ps1."""
    b = w.encode('utf-16-le')
    x = 2166136261
    for i in range(0, len(b), 2):
        x = ((x ^ (b[i] | b[i + 1] << 8)) * 16777619) & 0xffffffff
    return x


def _listed(w):
    if _hash(w) in EXACT:
        return True
    for i in range(min(4, len(w))):
        if i and w[i - 1] not in PREFIXES:
            break
        if _hash(w[i:]) in STEMS:
            return True
    return False


def _fix_finals(w):
    """Final letter forms only at the end of the word, as in FixFinals() in src/HebFix.ps1."""
    for f, n in zip(FINALS, NON_FINALS):
        w = w[:-1].replace(f, n) + (w[-1:].replace(n, f))
    return w


def is_rude(word):
    w = re.sub('[A-Z]', lambda m: m.group().lower(), word)
    return bool(w) and (_listed(w) or _listed(_fix_finals(w)))


def _with_note(lines):
    """Adds NOTE at the end of the # header, once. Lines keep their own endings."""
    n = 0
    while n < len(lines) and lines[n].lstrip('\ufeff').startswith('#'):
        if lines[n].rstrip('\r\n') == NOTE:
            return lines
        n += 1
    end = '\r\n' if lines and lines[0].endswith('\r\n') else '\n'
    return lines[:n] + [NOTE + end] + lines[n:]


def clean_freq(lines):
    """Lines of 'word count'. Returns (lines, number of words removed)."""
    out = [l for l in lines if l.startswith('#') or not is_rude(l.split(' ')[0].strip())]
    return _with_note(out), len(lines) - len(out)


def clean_pairs(lines):
    """Lines of 'word <TAB> total <TAB> next q next q ...'. The totals are kept as they are.
    Returns (lines, first words removed, pairs removed with them or as the next word, lines left with no pairs)."""
    out, firsts, pairs, emptied = [], 0, 0, 0
    for line in lines:
        body = line.rstrip('\r\n')
        f = body.split('\t')
        if body.startswith('#') or len(f) < 3:
            out.append(line)
            continue
        nx = f[2].split(' ')
        if is_rude(f[0]):
            firsts += 1
            pairs += len(nx) // 2
            continue
        keep = [x for i in range(0, len(nx) - 1, 2) if not is_rude(nx[i]) for x in nx[i:i + 2]]
        if len(keep) == len(nx):
            out.append(line)
            continue
        pairs += (len(nx) - len(keep)) // 2
        if keep:
            out.append('\t'.join(f[:2] + [' '.join(keep)] + f[3:]) + line[len(body):])
        else:
            emptied += 1
    return _with_note(out), firsts, pairs, emptied


def write_pairs(path, data):
    with gzip.GzipFile(path, 'wb', 9, mtime=0) as f:
        f.write(data)


def _split(data):
    return [l for l in re.split('(?<=\n)', data.decode('utf-8')) if l]


def main():
    for name in ('he-freq.txt', 'he-freq-aosp.txt'):
        path = os.path.join(SRC, name)
        with open(path, 'rb') as f:
            data = f.read()
        lines, removed = clean_freq(_split(data))
        new = ''.join(lines).encode('utf-8')
        if new != data:
            with open(path, 'wb') as f:
                f.write(new)
        print('%s: removed %d words' % (name, removed))
    path = os.path.join(SRC, 'he-pairs.txt.gz')
    with gzip.open(path, 'rb') as f:
        data = f.read()
    lines, firsts, pairs, emptied = clean_pairs(_split(data))
    new = ''.join(lines).encode('utf-8')
    if new != data:
        write_pairs(path, new)
    print('he-pairs.txt.gz: removed %d first words, %d pairs, %d lines left with no pairs' % (firsts, pairs, emptied))


if __name__ == '__main__':
    main()
