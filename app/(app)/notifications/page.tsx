// Batch A7: trang Thông báo. Pilot chưa có email, mọi việc cần làm được báo ở đây và ở chuông trên thanh điều hướng.
import { Suspense } from "react";
import { Formi } from "@/components/brand/formi";
import { NotificationList, type Notification } from "@/components/notification-list";
import { rpc } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Thông báo" };

export default function NotificationsPage() {
  return (
    <div className="space-y-6">
      <div className="space-y-1">
        <h1 className="t-lt">Thông báo</h1>
        <p className="t-sub c2">
          Fillback báo ở đây khi form được duyệt, có lượt chờ đối soát, lượt được chấp nhận hoặc bị từ chối, và khi có kết
          quả khiếu nại. Bấm vào thông báo để mở đúng màn hình cần làm.
        </p>
      </div>
      <Suspense fallback={<div className="card-soft h-40 animate-pulse" />}>
        <List />
      </Suspense>
    </div>
  );
}

async function List() {
  const supabase = await createClient();
  const items = await rpc<Notification[]>(supabase, "fn_my_notifications", { p_limit: 100 });
  if (!items.length) {
    return (
      <div className="shadow-soft flex flex-col items-center gap-3 rounded-3xl bg-card px-6 py-12 text-center">
        <Formi state="sleep" size={112} />
        <p className="t-hl">Chưa có thông báo nào</p>
        <p className="t-sub c2 max-w-[360px]">Khi form hoặc lượt của bạn có thay đổi cần biết, thông báo sẽ hiện ở đây.</p>
      </div>
    );
  }
  return <NotificationList items={items} />;
}
