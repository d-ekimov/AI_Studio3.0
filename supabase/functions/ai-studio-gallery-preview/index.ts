// Owner-only read-only pilot; database allowlist remains authoritative.
import { createGalleryHandler } from '../_shared/gallery-service.mjs';
Deno.serve(createGalleryHandler({
  enabled: true,
  readOnly: true,
  baseUrl: Deno.env.get('SUPABASE_URL'),
  publishableKey: Deno.env.get('SUPABASE_ANON_KEY') ?? Deno.env.get('SUPABASE_PUBLISHABLE_KEY'),
  serviceRoleKey: Deno.env.get('SUPABASE_SERVICE_ROLE_KEY'),
  allowedOrigin: 'https://d-ekimov.github.io',
}));
