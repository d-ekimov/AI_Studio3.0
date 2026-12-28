// Review-only edge candidate. Do not deploy or enable until separately approved.
import { createGalleryHandler } from '../_shared/gallery-service.mjs';
Deno.serve(createGalleryHandler({
  enabled: Deno.env.get('AI_STUDIO_GALLERY_ENABLED') === 'true',
  baseUrl: Deno.env.get('SUPABASE_URL'),
  publishableKey: Deno.env.get('SUPABASE_ANON_KEY') ?? Deno.env.get('SUPABASE_PUBLISHABLE_KEY'),
  serviceRoleKey: Deno.env.get('SUPABASE_SERVICE_ROLE_KEY'),
  allowedOrigin: Deno.env.get('AI_STUDIO_GALLERY_ALLOWED_ORIGIN') ?? null,
}));
