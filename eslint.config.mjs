import { dirname } from "path";
import { fileURLToPath } from "url";
import { FlatCompat } from "@eslint/eslintrc";

const __filename = fileURLToPath(import.meta.url);
const __dirname = dirname(__filename);

const compat = new FlatCompat({
  baseDirectory: __dirname,
});

const eslintConfig = [
  // Bỏ qua thư mục build và thư mục thư viện, vì đây là code máy tạo ra, không phải code của nhóm.
  { ignores: [".next/**", "node_modules/**", "out/**", "coverage/**"] },
  ...compat.extends("next/core-web-vitals", "next/typescript"),
  // File cấu hình Tailwind dùng require() từ lúc dựng project, cho phép riêng file này.
  {
    files: ["tailwind.config.ts"],
    rules: { "@typescript-eslint/no-require-imports": "off" },
  },
];

export default eslintConfig;