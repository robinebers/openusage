import Image from "next/image";
import { OpenUsageIcon } from "@/lib/icons";

export function AppIcon({ size }: { size: number }) {
  return <Image alt="" src="/openusage.webp" width={size} height={size} unoptimized />;
}

export function AppLogo() {
  return (
    <span className="app-logo">
      <OpenUsageIcon aria-hidden="true" width={23} height={23} />
      OpenUsage
    </span>
  );
}

export function GitHubMark({ size = 18 }: { size?: number }) {
  return (
    <svg aria-hidden="true" width={size} height={size} viewBox="0 0 16 16" fill="currentColor">
      <path d="M8 0a8 8 0 0 0-2.53 15.59c.4.07.55-.17.55-.38v-1.49c-2.23.49-2.7-.95-2.7-.95-.36-.93-.89-1.17-.89-1.17-.73-.5.05-.49.05-.49.8.06 1.23.83 1.23.83.72 1.22 1.88.87 2.34.66.07-.52.28-.87.51-1.07-1.78-.2-3.65-.89-3.65-3.95 0-.87.31-1.59.82-2.15-.08-.2-.35-1.02.08-2.12 0 0 .67-.21 2.2.82a7.66 7.66 0 0 1 4 0c1.53-1.04 2.2-.82 2.2-.82.43 1.1.16 1.92.08 2.12.51.56.82 1.28.82 2.15 0 3.07-1.88 3.74-3.66 3.94.29.25.54.74.54 1.49v2.2c0 .21.14.46.55.38A8 8 0 0 0 8 0Z" />
    </svg>
  );
}
