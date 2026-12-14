import { defineConfig } from 'astro/config';
import tailwindcss from '@tailwindcss/vite';

export default defineConfig({
  site: 'https://porthole.app',
  vite: {
    plugins: [tailwindcss()],
  },
});
