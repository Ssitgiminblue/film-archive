#!/usr/bin/env python3
"""Restore downloaded Film Archive Drive files into a NEW library. Never overwrites."""
import argparse, hashlib, json, shutil, sqlite3, uuid
from pathlib import Path

def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''): h.update(chunk)
    return h.hexdigest()

def restore(download, manifest_path, destination):
    manifest = json.loads(manifest_path.read_text(encoding='utf-8'))
    if manifest.get('format') != 'FilmArchiveFiles' or manifest.get('schemaVersion') != 1:
        raise ValueError('지원하지 않는 백업 형식입니다.')
    library_id = str(uuid.UUID(manifest['libraryID']))
    entries = [manifest['database'], *manifest['files']]
    if manifest['database']['path'] != 'archive.sqlite': raise ValueError('DB 경로 오류')
    paths = set()
    for entry in entries:
        name = entry['path']; path = Path(name)
        if path.is_absolute() or '..' in path.parts or '\\' in name or name != path.as_posix():
            raise ValueError('안전하지 않은 복구 경로: ' + name)
        if name != 'archive.sqlite' and not name.startswith('images/'):
            raise ValueError('지원하지 않는 복구 경로: ' + name)
        if name in paths: raise ValueError('중복 복구 경로: ' + name)
        paths.add(name)
    if destination.exists(): raise ValueError('복구 대상은 아직 존재하지 않는 새 폴더여야 합니다.')
    by_size = {}
    for p in download.rglob('*'):
        if p.is_file() and not p.is_symlink(): by_size.setdefault(p.stat().st_size, []).append(p)
    cache = {}; sources = []
    for entry in entries:
        expected = entry['digest']; found = None
        # Drive downloads can rename files with duplicate names. Match bytes, not display names.
        for p in by_size.get(expected['bytes'], []):
            if p not in cache: cache[p] = digest(p)
            if cache[p] == expected['sha256']: found = p; break
        if found is None: raise ValueError('누락되었거나 손상된 백업 파일: ' + entry['path'])
        sources.append((found, destination / entry['path']))
    destination.mkdir(parents=True)
    for src, dst in sources:
        dst.parent.mkdir(parents=True, exist_ok=True); shutil.copy2(src, dst)
    db = sqlite3.connect('file:' + str(destination / 'archive.sqlite') + '?mode=ro', uri=True)
    try:
        if db.execute('pragma integrity_check').fetchone()[0] != 'ok': raise ValueError('DB 무결성 검사 실패')
        if db.execute('pragma foreign_key_check').fetchall(): raise ValueError('DB 연결 관계 검사 실패')
        for payload, in db.execute('select payload from frames'):
            frame = json.loads(payload)
            if frame.get('image') and 'images/' + frame['image'] not in paths:
                raise ValueError('DB에서 참조하는 사진이 백업 목록에 없습니다.')
    finally: db.close()
    (destination / '.drive-library-id').write_text(library_id, encoding='utf-8')
    print(f'복구 완료: {len(entries) - 1}개 파일. 대상: {destination}')

if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('download', type=Path, help='Drive에서 내려받아 압축을 푼 보관함 폴더 전체')
    p.add_argument('manifest', type=Path, help='복구할 시점의 backups/.../manifest.json')
    p.add_argument('destination', type=Path, help='새 보관함 폴더(기존 폴더는 거부)')
    args = p.parse_args()
    restore(args.download.resolve(), args.manifest.resolve(), args.destination.resolve())
