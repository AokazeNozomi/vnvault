import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';

export default defineConfig({
  site: process.env.DOCS_SITE,
  integrations: [
    starlight({
      title: 'VNVault',
      sidebar: [
        { label: 'Start here', slug: '' },
        { label: 'Guides', items: ['downloads', 'generated/linux', 'generated/privacy', 'generated/saves', 'generated/extensions'] },
        { label: 'Reference', items: [
          'generated/rpc',
          { label: 'HTTP · Scalar', link: '/http/' },
          { label: 'Dart client', link: '/dart/' },
          { label: 'OpenAPI specification', link: '/openapi.yaml' },
          { label: 'Extension index schema', link: '/index.schema.json' },
        ] },
      ],
    }),
  ],
});
