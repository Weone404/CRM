#!/usr/bin/env python3
"""Fleet: turn a DGCA "List of Non-Scheduled Operators" PDF into the JSON that CRM > Fleet > Settings > "Update the DGCA list" accepts.

    pip install pdfplumber
    python3 dgca_list.py NSOP.pdf 2026-10-31 > nsop.json     (date = "Updated as on" printed on the PDF)

Checks every operator's aircraft count against the PDF's own "No. of Aircraft" column and stops if any differ.
Rows that continue onto the next page and the repeated first-row template on each page are handled (see migration 156b).
"""
import json, re, sys
import pdfplumber

def clean(s): return re.sub(r'\s+', ' ', (s or '')).strip()

def parse(path):
    pdf = pdfplumber.open(path)
    ops = []; cur = None
    # the first data row is printed again on top of every page: drop characters that sit at the same spot on several pages
    key = lambda c: (c['text'], round(c['x0'],1), round(c['top'],1))
    pick = [pdf.pages[i] for i in (1, 2, 5) if i < len(pdf.pages)]
    common = set.intersection(*[set(map(key, pg.chars)) for pg in pick]) if len(pick) >= 2 else set()
    for pi, page in enumerate(pdf.pages):
        if pi > 0: page = page.filter(lambda o: o.get('object_type') != 'char' or key(o) not in common)
        for tb in page.extract_tables():
            for r in tb:
                if len(r) < 10: continue
                sno, name, contact, aop, valid, n, kind, model, reg, seats = r[:10]
                if sno and ('S. NO' in sno or 'List of' in (sno or '')): continue
                if kind and 'Aircraft Type' in kind: continue
                sn = clean(sno)
                new = sn and sn.isdigit() and not (pi > 0 and sn == '1')
                if new:
                    cur = dict(sno=int(sn), raw_name=name or '', contact=contact or '', aop=clean(aop), valid=clean(valid), n=clean(n), page=pi+1, aircraft=[])
                    ops.append(cur)
                elif cur is not None and pi > 0 and sn == '1':
                    pass
                elif cur is not None and (name or contact):
                    if True:
                        cur['raw_name'] += '\n' + (name or ''); cur['contact'] += '\n' + (contact or '')
                if cur is not None and reg and clean(reg).startswith('VT'):
                    cur['aircraft'].append(dict(kind=clean(kind), model=clean(model), reg=clean(reg).replace(' ', ''), seats=clean(seats)))

    return ops

def cl(s): return re.sub(r'[ \t]+', ' ', s or '').strip()
END = re.compile(r'(Ltd\.?,?|Limited|LLP|Ltd\.\)?|\(JATAYU\)|\(ECOJET\)|\(Air Safari\)|\(Aviation Division\))\s*$', re.I)
def split_name(raw):
    lines = [cl(l) for l in raw.split('\n') if cl(l)]
    name = []
    for i, l in enumerate(lines):
        name.append(l)
        if END.search(l):
            # absorb a following "(...)" or "Ltd." continuation
            j = i + 1
            while j < len(lines) and re.match(r'^(\(.*\)|Ltd\.?|Private Limited|Pvt\. Ltd\.?)$', lines[j], re.I):
                name.append(lines[j]); j += 1
            return ' '.join(name), ', '.join(lines[j:])
        if i >= 2: break
    return lines[0], ', '.join(lines[1:])
def contacts(c):
    c = re.sub(r'(?<=\b[A-Za-z]) (?=[A-Za-z]\b)', '', c)  # "T e l" -> "Tel"
    c = re.sub(r'(?<=\d) (?=\d\b)', '', c)                  # "0 1 1" -> "011"
    lines = [cl(l) for l in c.split('\n') if cl(l)]; joined = []
    for l in lines:                                          # e-mail addresses wrapped onto the next line
        if joined and '@' in joined[-1] and re.fullmatch(r'[\w.\-]+', l) and ':' not in l: joined[-1] += l
        else: joined.append(l)
    flat = ' '.join(joined)
    tel = re.search(r'Tel\s*:?\s*(.*?)(?=Fax|E-?mail|$)', flat, re.I)
    em = re.findall(r'[\w.+-]+@[\w-]+(?:\.[\w-]+)+', flat.replace(' @', '@').replace('@ ', '@'))
    phones = []
    if tel:
        for p in re.split(r'[,/;]| or ', tel.group(1)):
            d = re.sub(r'[^\d+]', '', p)
            if len(re.sub(r'\D', '', d)) >= 8: phones.append(cl(p).strip(' :,'))
    return phones, sorted(set(e.rstrip('.;') for e in em))
CITIES = ['New Delhi','Delhi','Gurugram','Gurgaon','Noida','Mumbai','Pune','Bengaluru','Bangalore','Chennai','Kolkata','Hyderabad','Ahmedabad','Jaipur','Surat','Kochi','Thrissur','Coimbatore','Tirupur','Lucknow','Kanpur','Chandigarh','Ludhiana','Jalandhar','Jodhpur','Thane','Jamnagar','Hubballi','Bhubaneswar','Angul','Gandhinagar','Thiruvananthpuram','Thiruvananthapuram','Kolhapur','Jhajjar','Dehradun','Pauri','North 24 Parganas','Jaysingpur','Jam Nagar','Jamnagar']
NORM = {'Jam Nagar':'Jamnagar','Thiruvananthpuram':'Thiruvananthapuram','Gurgaon':'Gurugram','Bangalore':'Bengaluru','Delhi':'New Delhi','Tirupur':'Tiruppur'}
def city(addr):
    addr = addr.replace('А','A').replace('І','I').replace('Μ','M').replace('М','M').replace('Н','H')
    best = None
    for cty in CITIES:
        m = [x.start() for x in re.finditer(re.escape(cty), addr, re.I)]
        if m and (best is None or m[-1] > best[1]): best = (cty, m[-1])
    return NORM.get(best[0], best[0]) if best else None
HELI = re.compile(r'A109|A119|AS ?3[56]|H1[346]|BELL|EC ?1[3-5]|DAUPHIN|AW ?1[0-9]|S-76|SIKORSKY|MI-17|ROBINSON|R44|R66|ALH|DHRUV|MBB|SA 365|AGUSTA|KOALA|ECUREUIL|EUROCOPTER')
def klass(kind, model):
    m = model.upper()
    if kind == 'RW': return 'helicopter'
    if kind == 'B': return 'balloon'
    if re.search(r'737|A319|A320|EMBRAER 190|ERJ|EMB.?135|EMB 135|LEGACY|LINEAGE|GLOBAL|BD-?700|G-?7500|G6000|BD-?100|CHALLENGER|CL.?60|GULFSTREAM|G-?150|G-?200|G550|GV-SP|FALCON|CITATION|CJ1|CJ2|560|HAWKER|LEARJET|PHENOM|EMB-?500|PC-24|PREMIER', m): return 'jet'
    if re.search(r'KING ?AIR|KINGAIR|B-?200|B-?300|B 200|C-?90|PC-12|CARAVAN|208B|DORNIER|DO-228|TWIN OTTER|DHC-6|P-?180|300LW|SKA', m): return 'turboprop'
    return 'piston'
def seats(s):
    d = re.match(r'^(\d+)', s.replace(' ', ''))
    return (int(d.group(1)) if d else None), ('cargo' if 'Cargo' in s else 'aerial' if 'Aerial' in s else None)
def aop(a):
    m = re.search(r'(\d+)\s*/\s*(\d{4})', re.sub(r'(?<=\d) (?=\d)', '', a)); return f'{int(m.group(1)):02d}/{m.group(2)}' if m else cl(a)
def dt(v):
    m = re.search(r'(\d{2})\.(\d{2})\.(\d{4})', v); return f'{m.group(3)}-{m.group(2)}-{m.group(1)}' if m else None

def build(ops):
    rows = []
    for o in ops:
        name, addr = split_name(o['raw_name']); name = re.sub(r' HN$', '', name.rstrip(' ,')); ph, em = contacts(o['contact'])
        r = dict(sno=o['sno'], name=name, address=addr, city=city(addr), phones=ph, emails=em, aop=aop(o['aop']), valid=dt(o['valid']), aircraft=[])
        for a in o['aircraft']:
            kind = a['kind'] if a['kind'] in ('FW', 'RW', 'B') else ('B' if 'BALLOON' in a['model'].upper() else 'RW' if HELI.search(a['model'].upper()) else 'FW')
            st, note = seats(a['seats'])
            r['aircraft'].append(dict(reg=a['reg'], kind=kind, model=cl(a['model']), **{'class': klass(kind, a['model'])}, seats=st, seats_note=note))
        rows.append(r)
    return rows

if __name__ == '__main__':
    if len(sys.argv) < 3: sys.exit(__doc__)
    ops = parse(sys.argv[1])
    bad = [o for o in ops if str(len(o['aircraft'])) != re.sub(r'\D', '', o['n'])[-len(str(len(o['aircraft']))):]]
    if bad:
        sys.exit('Aircraft count differs from the PDF for: ' + ', '.join(f"{o['sno']} ({len(o['aircraft'])} vs {o['n']})" for o in bad))
    rows = build(ops)
    print(f'{len(rows)} operators, {sum(len(r["aircraft"]) for r in rows)} aircraft', file=sys.stderr)
    json.dump({'list_date': sys.argv[2], 'operators': rows}, sys.stdout, ensure_ascii=False, indent=1)
