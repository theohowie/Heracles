/** @type {import('tailwindcss').Config} */
export default {
  content: ['./index.html', './src/**/*.{js,ts,html}'],
  theme: {
    extend: {
      fontFamily: {
        display: ['"Space Grotesk"', '"Futura"', '"Noto Sans SC"', 'sans-serif'],
        sans: ['"Space Grotesk"', '"Inter"', '"Noto Sans SC"', 'system-ui', 'sans-serif'],
        mono: ['"JetBrains Mono"', 'ui-monospace', 'monospace'],
      },
      colors: {
        highlight: '#990900',
        ink: '#000000',
        body: '#363636',
      },
    },
  },
  plugins: [],
};
