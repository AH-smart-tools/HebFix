"""Builds src/he-pairs.txt.gz: how often Hebrew words follow each other in books.

Source: Google Books Ngram Viewer, Hebrew 2-grams, version 20090715
(https://books.google.com/ngrams/info), licensed CC BY 3.0
(https://registry.opendata.aws/google-ngrams/).
That version keeps words as written (2012 splits prefixes like ו/ב/ל into separate tokens).

Only books from 1948 on are counted. Kept pairs:
  - the first word among the VOCAB most common first words, and the pair seen at least MIN_COUNT times
  - any pair with one of the CONFUSED words, seen at least 40 times (the dataset's own cutoff)
Offensive words are then removed (build/clean_words.py).
Output lines:  word <TAB> times it was followed by a Hebrew word <TAB> next q next q ...
where q = round(2 * log2(times the pair was seen)).

Usage: python3 build/make-pairs.py [workdir]   (downloads ~1 GB; needs internet)
"""
import collections, io, math, multiprocessing, os, re, sys, urllib.request, zipfile
import clean_words

BASE = 'https://storage.googleapis.com/books/ngrams/books/googlebooks-heb-all-2gram-20090715-%d.csv.zip'
FILES, FROM_YEAR, VOCAB, MIN_COUNT = 100, 1948, 30000, 200
HEB = re.compile(r'^[\u05d0-\u05ea]+$')
# Valid words that are easy to swap (CONFUSED in src/HebFix.ps1): every pair with them is kept, to decide by context.
# Besides אם/עם and לא/לו: sound-alike pairs, then pairs of swapped neighbouring letters (את/תא), all of which passed
# a check on real 3-word phrases (see the PRs).
CONFUSED_PAIRS = """אם עם לא לו ולא ולו
את עת כל קל אין עין כך כח אשר עשר העם האם עליו אליו עליה אליה עלינו אלינו עליהם אליהם עלי אלי
ראה רעה כבר חבר חיים קיים עשה אשה הכל החל אלו עלו שבת שבט לכם לחם אור עור שאר שער מעלה מאלה להביא להביע שבא שבע
את תא אני אין מה הם שלך שכל יכול יוכל כאן אכן שאני שאין למה להם מי ים חושב חשוב כמה מכה אותה ואתה
ואני ואין עוד ועד שלא שאל אתם אמת אותם ואתם שוב שבו בוא באו שום שמו שלום לשום שהם השם שהם שמה מדי מיד
שנים נשים די יד שלהם שלמה לשם שלם עבור עברו עבור עובר בית בתי ואת אות ילד ליד לכל כלל ללא לאל בא אב
זוכר זכור שנה שהן אוי ואי מהם ממה קשר שקר אליו אילו רב בר מכל מלך שאם אשם בהם במה ישר שיר עובדת עבודת
שמי שים מוות מותו עבד בעד המלך מהלך השנים הנשים שומר שמור שגם גשם שינה שניה מאות אמות חומר חמור מאה אמה האב אהב
מכות כמות אתו אות"""
CONFUSED = set(CONFUSED_PAIRS.split())


def one(i):
    data = None
    for _ in range(4):
        try:
            data = urllib.request.urlopen(BASE % i, timeout=300).read(); break
        except Exception as e:
            err = e
    if data is None:
        raise err
    c = collections.Counter()
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        for name in z.namelist():
            for line in io.TextIOWrapper(z.open(name), encoding='utf-8', errors='replace'):
                f = line.split('\t')
                if len(f) < 3 or int(f[1]) < FROM_YEAR: continue
                w = f[0].split(' ')
                if len(w) == 2 and HEB.match(w[0]) and HEB.match(w[1]):
                    c[f[0]] += int(f[2])
    return c


def main():
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'src', 'he-pairs.txt.gz')
    pairs = collections.Counter()
    with multiprocessing.Pool(6) as p:
        for n, c in enumerate(p.imap_unordered(one, range(FILES))):
            pairs.update(c); print('file', n + 1, 'of', FILES, file=sys.stderr)
    total = collections.Counter()
    for k, c in pairs.items():
        total[k.split(' ')[0]] += c
    vocab = set(w for w, _ in total.most_common(VOCAB))
    groups = collections.defaultdict(list)
    for k, c in pairs.items():
        a, b = k.split(' ')
        if (c >= MIN_COUNT and a in vocab) or a in CONFUSED or b in CONFUSED:
            groups[a].append((-c, b))
    lines = ['# Hebrew word pairs. Source: Google Books Ngram Viewer, Hebrew 2-grams (version 20090715), books from %d on.' % FROM_YEAR,
             '# https://books.google.com/ngrams - License: CC BY 3.0 (https://creativecommons.org/licenses/by/3.0/). Built by build/make-pairs.py',
             '# word <TAB> times followed by a Hebrew word <TAB> next q next q ... ; q = round(2*log2(times the pair was seen))']
    for a in sorted(groups):
        nx = ' '.join('%s %d' % (b, round(2 * math.log2(-nc))) for nc, b in sorted(groups[a]))
        lines.append('%s\t%d\t%s' % (a, total[a], nx))
    lines, _, removed, _ = clean_words.clean_pairs([l + '\n' for l in lines])
    clean_words.write_pairs(out, ''.join(lines).encode('utf-8'))
    print('wrote', out, os.path.getsize(out), 'bytes,', sum(len(g) for g in groups.values()) - removed, 'pairs', file=sys.stderr)


if __name__ == '__main__':
    main()
