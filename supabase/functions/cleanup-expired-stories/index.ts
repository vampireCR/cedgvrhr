import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-applebook-cron-secret',
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405);

  const expected = Deno.env.get('APPLEBOOK_STORY_CLEANUP_SECRET');
  const supplied = req.headers.get('x-applebook-cron-secret');
  if (!expected || !supplied || supplied !== expected) {
    return json({ error: 'Unauthorized' }, 401);
  }

  const url = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !serviceKey) return json({ error: 'Server configuration missing' }, 500);

  const admin = createClient(url, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const batchSize = 200;
  const { data: expired, error: readError } = await admin
    .from('ab_stories')
    .select('id, media_path')
    .lte('expires_at', new Date().toISOString())
    .order('expires_at', { ascending: true })
    .limit(batchSize);

  if (readError) return json({ error: 'Could not read expired stories', details: readError.message }, 500);
  if (!expired?.length) return json({ deletedStories: 0, deletedMedia: 0 });

  const paths = [...new Set(expired.map((row) => row.media_path).filter((p): p is string => Boolean(p)))];
  let deletedMedia = 0;

  // Storage files must be removed through the Storage API, not by deleting storage.objects rows.
  if (paths.length) {
    const { error: storageError } = await admin.storage.from('story-media').remove(paths);
    if (storageError) {
      // Keep the story rows so the next scheduled run can retry cleanup.
      return json({ error: 'Storage cleanup failed; story rows retained for retry', details: storageError.message }, 502);
    }
    deletedMedia = paths.length;
  }

  const ids = expired.map((row) => row.id);
  const { error: deleteError, count } = await admin
    .from('ab_stories')
    .delete({ count: 'exact' })
    .in('id', ids);

  if (deleteError) return json({ error: 'Media removed but story row cleanup failed', details: deleteError.message, deletedMedia }, 500);
  return json({ deletedStories: count ?? ids.length, deletedMedia });
});
