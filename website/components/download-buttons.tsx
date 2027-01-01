import { ArrowUpRight } from "lucide-react";
import { TrackedLink } from "@/components/tracked-link";
import { AppleIcon } from "@/lib/icons";
import { RELEASES_URL, type Release } from "@/lib/github";
import { external } from "@/lib/utils";

export function MacDownload({ stable, event }: { stable: Release | null; event: string }) {
  return (
    <TrackedLink
      event={event}
      href={stable?.downloadUrl ?? `${RELEASES_URL}/latest`}
      className="download-button"
    >
      <AppleIcon aria-hidden="true" width={17} height={21} />
      Download for Mac
    </TrackedLink>
  );
}

export function DownloadButtons({ stable, beta }: { stable: Release | null; beta: Release | null }) {
  return (
    <div className="install-options">
      <MacDownload stable={stable} event="cta_download_clicked" />
      <TrackedLink event="cta_beta_clicked" href={beta?.url ?? RELEASES_URL} {...external} className="beta-link">
        Join the beta <ArrowUpRight size={16} />
      </TrackedLink>
    </div>
  );
}
