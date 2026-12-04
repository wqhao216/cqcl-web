"use client";

import { useRouter } from "next/navigation";
import { RobotConnect } from "@/components/poster/robot-connect";

// Kết nối robot cho form đã mở (trang Quản lý lượt).
export function RobotConnectInline({ surveyId }: { surveyId: string }) {
  const router = useRouter();
  return <RobotConnect compact ensureSurveyId={async () => surveyId} onConnected={() => router.refresh()} />;
}
