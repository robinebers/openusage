import type { Metadata, Viewport } from "next";
import { GeistSans } from "geist/font/sans";
import { GeistMono } from "geist/font/mono";
import { Analytics } from "@vercel/analytics/next";
import { getProviders, providerSummary } from "@/lib/providers";
import "./globals.css";

const siteUrl = "https://www.openusage.ai";
const title =
  "OpenUsage - AI Limits Tracker for Cursor, Claude Code, Codex and more";
async function getDescription() {
  const { providers } = await getProviders();
  return `Track AI usage, rate limits and reset times in your Mac menu bar. Works with ${providerSummary(providers)}. Free and open source for macOS.`;
}

export async function generateMetadata(): Promise<Metadata> {
  return metadata(await getDescription());
}

const metadata = (description: string): Metadata => ({
  metadataBase: new URL(siteUrl),
  title: {
    default: title,
    template: "%s · OpenUsage",
  },
  description,
  applicationName: "OpenUsage",
  keywords: [
    "AI usage tracker",
    "AI limits",
    "Claude Code usage",
    "Codex usage",
    "Cursor usage",
    "token tracking",
    "macOS menu bar app",
    "open source",
  ],
  authors: [{ name: "Robin Ebers", url: "https://itsbyrob.in" }],
  creator: "Robin Ebers",
  alternates: { canonical: "/" },
  robots: {
    index: true,
    follow: true,
    googleBot: {
      index: true,
      follow: true,
      "max-image-preview": "large",
      "max-snippet": -1,
    },
  },
  openGraph: {
    title,
    description,
    type: "website",
    url: siteUrl,
    siteName: "OpenUsage",
    locale: "en_US",
  },
  twitter: {
    card: "summary_large_image",
    title,
    description,
    creator: "@robinebers",
  },
});

export const viewport: Viewport = {
  themeColor: "#0d1b1f",
};

const jsonLd = (description: string) => ({
  "@context": "https://schema.org",
  "@type": "SoftwareApplication",
  name: "OpenUsage",
  applicationCategory: "DeveloperApplication",
  operatingSystem: "macOS 15+",
  description,
  url: siteUrl,
  offers: { "@type": "Offer", price: "0", priceCurrency: "USD" },
  author: { "@type": "Person", name: "Robin Ebers", url: "https://itsbyrob.in" },
});

export default async function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="en" className={`${GeistSans.variable} ${GeistMono.variable}`}>
      <body className="antialiased">
        <script
          type="application/ld+json"
          dangerouslySetInnerHTML={{ __html: JSON.stringify(jsonLd(await getDescription())) }}
        />
        {children}
        <Analytics />
      </body>
    </html>
  );
}
