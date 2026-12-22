// Supprime les fichiers mis en file par l'effacement automatique des données
// clients (photos d'adresse). Ne lit que la file : aucun paramètre accepté,
// aucune donnée renvoyée à part le nombre de fichiers traités.
import { createClient } from "npm:@supabase/supabase-js@2";

const json = (body: Record<string, unknown>, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) return json({ error: "server_configuration_missing" }, 500);
  const supabase = createClient(url, key);

  const { data: rows, error } = await supabase
    .from("storage_purge_queue")
    .select("id,bucket_id,name")
    .order("id")
    .limit(500);
  if (error) return json({ error: "queue_unavailable" }, 500);

  const byBucket = new Map<string, { ids: number[]; names: string[] }>();
  for (const r of rows ?? []) {
    const g = byBucket.get(r.bucket_id) ?? { ids: [], names: [] };
    g.ids.push(r.id);
    g.names.push(r.name);
    byBucket.set(r.bucket_id, g);
  }

  let done = 0;
  for (const [bucket, g] of byBucket) {
    const { error: removeError } = await supabase.storage.from(bucket).remove(g.names);
    if (removeError) continue;
    await supabase.from("storage_purge_queue").delete().in("id", g.ids);
    done += g.ids.length;
  }
  return json({ removed: done });
});
