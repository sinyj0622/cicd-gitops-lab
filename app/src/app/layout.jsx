export const metadata = { title: 'CI/CD GitOps Lab' };

export default function RootLayout({ children }) {
  return (
    <html lang="ko">
      <body style={{ fontFamily: 'system-ui, sans-serif', margin: 40 }}>{children}</body>
    </html>
  );
}
