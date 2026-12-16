#!/usr/bin/env python3
"""Import reviewed Finder folder comments. Fill blanks only; never change photos."""
from pathlib import Path
import argparse,sqlite3,json,datetime,unicodedata,re

def normalized(path):return unicodedata.normalize('NFC',str(Path(path)))
def plan(con, records):
 rolls={r['id']:r for (payload,) in con.execute('select payload from rolls') for r in [json.loads(payload)]}
 frames=[json.loads(p) for (p,) in con.execute('select payload from frames')]
 changes=[]
 for record in records:
  if not record['directory']:continue
  lines=[s.strip() for s in record['comment'].splitlines() if s.strip()]
  # Restrict parsing to reviewed camera/lens-shaped lines, not arbitrary instructions.
  if len(lines)<2 or not all(re.search(r'\d+(?:-\d+)?\s*mm',s,re.I) for s in lines[1:]):continue
  selected=[f for f in frames if f.get('originalPath') and normalized(Path(f['originalPath']).parent)==normalized(record['path'])]
  ids={f['rollID'] for f in selected}
  if len(ids)!=1:continue
  roll=rolls[next(iter(ids))];before=dict(roll)
  if not roll.get('camera','').strip():roll['camera']=lines[0]
  if not (roll.get('lenses') or '').strip():roll['lenses']='\n'.join(lines[1:])
  if roll!=before:changes.append(('rolls',roll['id'],before,dict(roll)))
  if len(lines)==2:
   for frame in selected:
    if not frame.get('lens','').strip():
     old=dict(frame);frame['lens']=lines[1];changes.append(('frames',frame['id'],old,dict(frame)))
 return changes

def run(library, records, apply=False):
 con=sqlite3.connect(library/'archive.sqlite',timeout=30)
 try:
  changes=plan(con,records)
  if apply and changes:
   backup=library/'backups'/('before-finder-equipment-'+datetime.datetime.now().strftime('%Y%m%d-%H%M%S')+'.sqlite')
   backup.parent.mkdir(exist_ok=True);dest=sqlite3.connect(backup);con.backup(dest);dest.close()
   con.execute('begin immediate')
   try:
    for table,id,before,after in changes:
     current=json.loads(con.execute(f'select payload from {table} where id=?',(id,)).fetchone()[0])
     if current!=before:raise RuntimeError('편집 충돌: 앱에서 롤 편집을 마친 뒤 다시 실행하세요.')
     con.execute(f'update {table} set payload=? where id=?',(json.dumps(after,ensure_ascii=False).encode(),id))
    con.commit()
   except:con.rollback();raise
   assert con.execute('pragma integrity_check').fetchone()[0]=='ok'
   assert not con.execute('pragma foreign_key_check').fetchall()
  return {'applied':apply,'rolls':sum(t=='rolls' for t,*_ in changes),'frames':sum(t=='frames' for t,*_ in changes),
    'details':[{'table':t,'id':id,'before':b,'after':a} for t,id,b,a in changes]}
 finally:con.close()
if __name__=='__main__':
 parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('library',type=Path);parser.add_argument('reviewed_comments',type=Path);parser.add_argument('--apply',action='store_true');parser.add_argument('--report',type=Path)
 args=parser.parse_args();report=run(args.library,json.loads(args.reviewed_comments.read_text()),args.apply)
 if args.report:args.report.write_text(json.dumps(report,ensure_ascii=False,indent=2))
 print(json.dumps({k:v for k,v in report.items() if k!='details'},ensure_ascii=False))
