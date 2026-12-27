import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';

export default defineConfig({
  site: process.env.DOCS_SITE,
  integrations: [
    starlight({
      title: 'VNVault',
      favicon: '/favicon.png',
      sidebar: [
        { label: 'Start here', slug: '' },
        { label: 'Play', items: ['generated/launcher', 'generated/linux', 'generated/privacy', 'generated/saves'] },
        { label: 'Operate', items: [
          'generated/deployment', 'generated/distribution', 'generated/host', 'generated/extensions',
        ] },
        { label: 'Develop', items: [
          'downloads', 'generated/testing', 'generated/packaging', 'generated/streaming', 'generated/playback',
        ] },
        { label: 'Reference', items: [
          'generated/rpc',
          'administration',
          { label: 'HTTP · Scalar', link: '/http/' },
          { label: 'Dart client', link: '/dart/' },
          { label: 'OpenAPI specification', link: '/openapi.yaml' },
          { label: 'Extension index schema', link: '/index.schema.json' },
        ] },
      ],
    }),
  ],
});
