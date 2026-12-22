"""Base locale : les rayons ont d'autres identifiants qu'en ligne.
Crée les rayons manquants puis réécrit demo_catalog.sql avec les identifiants locaux."""
import subprocess, sys
DB = "postgresql://postgres:postgres@127.0.0.1:54322/postgres"
tsv, src, dst = sys.argv[1:4]
def q(sql):
    return subprocess.run(["psql", DB, "-At", "-c", sql], check=True, capture_output=True, text=True).stdout.strip()
text = open(src).read()
for line in open(tsv, encoding="utf-8"):
    pid, slug, name = line.rstrip("\n").split("\t")
    esc = lambda s: s.replace("'", "''")
    local = q(f"select id from public.categories where slug='{esc(slug)}' or id='{pid}' limit 1")
    if not local:
        q(f"insert into public.categories(id,name,slug) values ('{pid}','{esc(name)}','{esc(slug)}')")
        local = pid
    print(slug, "->", local)
    text = text.replace(pid, local)
open(dst, "w").write(text)
