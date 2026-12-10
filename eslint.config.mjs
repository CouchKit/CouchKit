import tseslint from 'typescript-eslint';

export default tseslint.config(
  {
    ignores: [
      '**/node_modules/**',
      '**/.build/**',
      'docs/.vitepress/**',
      'docs/public/**',
      'Examples/ThreePoC/**',
      'Examples/Tsumiki/**',
    ],
  },
  ...tseslint.configs.recommended,
  {
    files: ['Examples/Couch*/game.ts'],
    languageOptions: {
      ecmaVersion: 2022,
      sourceType: 'module',
    },
    rules: {
      // Allow `/// <reference path="...couchkit.d.ts" />` in single-file no-build `.ts` scripts
      '@typescript-eslint/triple-slash-reference': 'off',
      // Allow intentional unused args/vars prefixed with `_` (common in callbacks/destructures)
      '@typescript-eslint/no-unused-vars': [
        'error',
        {
          argsIgnorePattern: '^_',
          varsIgnorePattern: '^_',
          caughtErrorsIgnorePattern: '^_',
        },
      ],
      // Allow explicit `any` only when genuinely needed for dynamic pad JSON payloads, warn otherwise
      '@typescript-eslint/no-explicit-any': 'off',
      // Enforce CouchKit's no-build erasable TypeScript constraints statically in editors & CI
      'no-restricted-syntax': [
        'error',
        {
          selector: 'TSEnumDeclaration',
          message: 'TypeScript `enum` emits runtime code and is not supported in no-build `.ts`. Use `const Foo = { ... } as const` with a union type, or bundle with esbuild.',
        },
        {
          selector: 'TSModuleDeclaration[declare!=true]',
          message: 'Runtime `namespace` is not supported in no-build `.ts`. Use a plain object or bundle with esbuild.',
        },
        {
          selector: 'TSParameterProperty',
          message: 'Constructor parameter properties (`public x: number`) emit runtime code and are not supported in no-build `.ts`. Declare the field and assign `this.x = x`.',
        },
        {
          selector: 'Decorator',
          message: 'Decorators are not supported in no-build `.ts`.',
        },
        {
          selector: 'ImportDeclaration[importKind!="type"]',
          message: 'Runtime `import` requires a bundler (`esbuild --bundle`). Use `import type` for types, or keep no-build `.ts` single-file.',
        },
        {
          selector: 'ExportDefaultDeclaration',
          message: 'Value `export` is not supported in single-file no-build `.ts`. Remove `export` (empty `export {}` is allowed).',
        },
        {
          selector: 'ExportNamedDeclaration[exportKind!="type"][declaration!=null]',
          message: 'Value `export` is not supported in single-file no-build `.ts`. Remove `export` (empty `export {}` and `export type` are allowed).',
        },
      ],
      // Catch browser globals that do NOT exist in CouchKit's JavaScriptCore tvOS runtime
      'no-restricted-globals': [
        'error',
        { name: 'fetch', message: '`fetch` does not exist in CouchKit TV runtime (no outbound HTTP).' },
        { name: 'XMLHttpRequest', message: '`XMLHttpRequest` does not exist in CouchKit TV runtime. Use `CouchKit.loadText`.' },
        { name: 'WebSocket', message: '`WebSocket` does not exist in CouchKit TV runtime. Use `CouchKit.sendToPad` / `onPadMessage`.' },
        { name: 'AudioContext', message: '`AudioContext` does not exist in CouchKit TV runtime. Use `CouchKit.playFoley` / `playTone` / `playMusic`.' },
        { name: 'webkitAudioContext', message: '`webkitAudioContext` does not exist in CouchKit TV runtime. Use `CouchKit.playFoley` / `playTone` / `playMusic`.' },
        { name: 'setTimeout', message: '`setTimeout` does not exist in CouchKit TV runtime. Drive timers from `requestAnimationFrame(nowMs)`.' },
        { name: 'setInterval', message: '`setInterval` does not exist in CouchKit TV runtime. Drive timers from `requestAnimationFrame(nowMs)`.' },
      ],
    },
  },
);
