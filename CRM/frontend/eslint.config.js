// Bug-catching rules only (no style rules): undefined names, broken hooks, duplicate keys, unreachable code.
// Run: npm run lint
import hooks from 'eslint-plugin-react-hooks';
import react from 'eslint-plugin-react';
import globals from 'globals';

export default [
  { ignores: ['dist/**', 'public/**', 'node_modules/**'] },
  {
    files: ['src/**/*.{js,jsx}'],
    languageOptions: { ecmaVersion: 2024, sourceType: 'module', parserOptions: { ecmaFeatures: { jsx: true } }, globals: { ...globals.browser } },
    plugins: { 'react-hooks': hooks, react },
    settings: { react: { version: '18' } },
    linterOptions: { reportUnusedDisableDirectives: false },
    rules: {
      'no-undef': 'error', 'react/jsx-no-undef': 'error', 'react-hooks/rules-of-hooks': 'error',
      'no-dupe-keys': 'error', 'no-dupe-args': 'error', 'no-unreachable': 'error', 'no-const-assign': 'error',
      'no-func-assign': 'error', 'no-import-assign': 'error', 'no-unsafe-optional-chaining': 'error',
      'no-self-assign': 'error', 'use-isnan': 'error', 'valid-typeof': 'error',
      'react/jsx-key': 'error', 'react/jsx-no-duplicate-props': 'error',
      'react/jsx-uses-vars': 'error', 'react/jsx-uses-react': 'error',
    },
  },
];
