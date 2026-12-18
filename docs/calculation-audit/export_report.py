"""将审查Markdown导出为可离线阅读的Word，不需要第三方依赖。"""
import re
import sys
from pathlib import Path
from xml.etree import ElementTree as ET
from zipfile import ZipFile, ZIP_DEFLATED

W = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'
R = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships'
ET.register_namespace('w', W)
ET.register_namespace('r', R)


def element(parent, tag, attrs=None):
    return ET.SubElement(parent, f'{{{W}}}{tag}', {f'{{{W}}}{k}': str(v) for k, v in (attrs or {}).items()})


def plain(text):
    text = re.sub(r'\[([^\]]+)\]\(([^)]+)\)', r'\1（\2）', text)
    return text.replace('**', '').replace('`', '')


def paragraph(parent, text, style=None):
    p = element(parent, 'p')
    if style:
        element(element(p, 'pPr'), 'pStyle', {'val': style})
    run = element(p, 'r')
    element(run, 't').text = plain(text)
    return p


def table(parent, lines):
    parsed = [[plain(c.strip()) for c in line.strip().strip('|').split('|')] for line in lines]
    parsed = [row for row in parsed if not all(re.fullmatch(r':?-+:?', c) for c in row)]
    columns = max(map(len, parsed))
    width = 9750 // columns
    tbl = element(parent, 'tbl')
    props = element(tbl, 'tblPr')
    element(props, 'tblW', {'w': 9750, 'type': 'dxa'})
    borders = element(props, 'tblBorders')
    for side in ('top', 'left', 'bottom', 'right', 'insideH', 'insideV'):
        element(borders, side, {'val': 'single', 'sz': 4, 'color': 'DCE2E9'})
    grid = element(tbl, 'tblGrid')
    for _ in range(columns):
        element(grid, 'gridCol', {'w': width})
    for i, values in enumerate(parsed):
        row = element(tbl, 'tr')
        if i == 0:
            element(element(row, 'trPr'), 'tblHeader')
        for value in values + [''] * (columns - len(values)):
            cell = element(row, 'tc')
            cp = element(cell, 'tcPr')
            element(cp, 'tcW', {'w': width, 'type': 'dxa'})
            if i == 0:
                element(cp, 'shd', {'fill': 'EAF0F6'})
            p = paragraph(cell, value, 'TableText')
            if i == 0:
                for run in p.findall(f'{{{W}}}r'):
                    run_props = element(run, 'rPr')
                    element(run_props, 'b')
                    run.remove(run_props)
                    run.insert(0, run_props)
    paragraph(parent, '')


def xml(root):
    return ET.tostring(root, encoding='utf-8', xml_declaration=True)


source = Path(sys.argv[1])
target = source.with_suffix('.docx')
doc = ET.Element(f'{{{W}}}document')
body = element(doc, 'body')
lines = source.read_text(encoding='utf-8-sig').splitlines()
i = 0
while i < len(lines):
    line = lines[i]
    if line.startswith('|'):
        group = []
        while i < len(lines) and lines[i].startswith('|'):
            group.append(lines[i])
            i += 1
        table(body, group)
        continue
    if line.strip():
        heading = re.match(r'^(#{1,3})\s+(.+)', line)
        if heading:
            paragraph(body, heading[2], 'Heading' + str(len(heading[1])))
        else:
            paragraph(body, '• ' + line[2:] if line.startswith('- ') else line)
    i += 1
sec = element(body, 'sectPr')
element(sec, 'pgSz', {'w': 11906, 'h': 16838})
element(sec, 'pgMar', {'top': 1100, 'bottom': 1100, 'left': 1078, 'right': 1078, 'header': 500, 'footer': 500})

styles = ET.Element(f'{{{W}}}styles')
defaults = element(styles, 'docDefaults')
rp = element(element(defaults, 'rPrDefault'), 'rPr')
element(rp, 'rFonts', {'ascii': 'Calibri', 'hAnsi': 'Calibri', 'eastAsia': 'Microsoft YaHei'})
element(rp, 'sz', {'val': 21})
element(rp, 'color', {'val': '263445'})
pp = element(element(defaults, 'pPrDefault'), 'pPr')
element(pp, 'spacing', {'after': 100, 'line': 310, 'lineRule': 'auto'})
for name, size, color in [('Normal', 21, '263445'), ('Heading1', 32, '243951'), ('Heading2', 27, '243951'), ('Heading3', 23, '354F68'), ('TableText', 18, '263445')]:
    st = element(styles, 'style', {'type': 'paragraph', 'styleId': name})
    element(st, 'name', {'val': name})
    if name.startswith('Heading'):
        sp = element(st, 'pPr')
        element(sp, 'keepNext')
        element(sp, 'outlineLvl', {'val': int(name[-1]) - 1})
        element(sp, 'spacing', {'before': 240, 'after': 140})
    spr = element(st, 'rPr')
    element(spr, 'sz', {'val': size})
    element(spr, 'color', {'val': color})
    if name.startswith('Heading'):
        element(spr, 'b')

content_types = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
<Default Extension="xml" ContentType="application/xml"/>
<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
</Types>'''
root_rels = '''<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>'''
document_rels = '''<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>'''
with ZipFile(target, 'w', ZIP_DEFLATED) as archive:
    archive.writestr('[Content_Types].xml', content_types)
    archive.writestr('_rels/.rels', root_rels)
    archive.writestr('word/document.xml', xml(doc))
    archive.writestr('word/styles.xml', xml(styles))
    archive.writestr('word/_rels/document.xml.rels', document_rels)
print(target)
