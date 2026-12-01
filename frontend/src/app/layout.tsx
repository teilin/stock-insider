import type { Metadata } from "next";
import Link from "next/link";
import { Geist, Geist_Mono } from "next/font/google";
import "./globals.css";

const geistSans = Geist({ variable: "--font-geist-sans", subsets: ["latin"] });
const geistMono = Geist_Mono({ variable: "--font-geist-mono", subsets: ["latin"] });

export const metadata: Metadata = {
  title: { default: "Insider Buying", template: "%s · Insider Buying" },
  description: "Companies where executives and directors are buying their own stock.",
};

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html lang="en" className={`${geistSans.variable} ${geistMono.variable} h-full antialiased`}>
      <body className="flex min-h-full flex-col font-sans">
        <header className="border-b border-line bg-surface">
          <div className="mx-auto flex max-w-6xl flex-wrap items-center gap-x-6 gap-y-3 px-4 py-3">
            <Link href="/" className="font-semibold tracking-tight">
              <span className="text-buy-text">▲</span> Insider Buying
            </Link>
            <nav className="flex gap-4 text-sm text-ink-2">
              <Link href="/" className="hover:text-ink">Top buys</Link>
              <Link href="/transactions" className="hover:text-ink">All trades</Link>
            </nav>
            <form action="/search" className="ml-auto w-full sm:w-72">
              <input
                name="q"
                type="search"
                placeholder="Search ticker, company or insider"
                aria-label="Search"
                className="w-full rounded-lg border border-line bg-plane px-3 py-1.5 text-sm outline-none focus:border-axis"
              />
            </form>
          </div>
        </header>
        <main className="mx-auto w-full max-w-6xl flex-1 px-4 py-8">{children}</main>
        <footer className="border-t border-line py-6 text-center text-xs text-ink-2">
          Data from SEC EDGAR (Form 4) and Finansinspektionen&apos;s insider register. For information only, not
          investment advice.
        </footer>
      </body>
    </html>
  );
}
