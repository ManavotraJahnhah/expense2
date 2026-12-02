/** @type {import('next').NextConfig} */
const nextConfig = {
  eslint: {
    ignoreDuringBuilds: true,
  },
  images: { unoptimized: true },
  // The Supabase anon key is stored on Netlify as SUPABASE_ANON_KEY. Expose it to
  // the browser bundle under the NEXT_PUBLIC_ name the app reads. The anon key is
  // public by design (access is enforced by Supabase row-level security).
  env: {
    NEXT_PUBLIC_SUPABASE_ANON_KEY:
      process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY || process.env.SUPABASE_ANON_KEY || '',
  },
};

module.exports = nextConfig;
