import Link from "next/link";
import { Suspense } from "react";
import { criteriaText, formatDate, rpc, type Criteria } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Bài phù hợp" };

type Item = {
  id: string;
  share_slug: string;
  title: string;
  objective: string | null;
  minutes: number;
  points: number;
  target_criteria: Criteria;
  deadline: string | null;
};

export default function SurveysPage() {
  return (
    <div className="space-y-5">
      <div>
        <h1 className="t-lt">Bài phù hợp với bạn</h1>
        <p className="t-sub text-muted-foreground">Điền bài của người khác để kiếm điểm, dùng điểm để đăng bài của bạn.</p>
      </div>
      <Suspense fallback={<p className="t-sub text-muted-foreground">Đang tải...</p>}>
        <List />
      </Suspense>
    </div>
  );
}

async function List() {
  const supabase = await createClient();
  const items = await rpc<Item[]>(supabase, "fn_list_surveys_for_me");

  if (!items.length) {
    return (
      <div className="c2 space-y-2 p-6 text-center">
        <p className="t-hl">Chưa có bài phù hợp</p>
        <p className="t-sub text-muted-foreground">
          Hoàn thiện hồ sơ để thấy nhiều bài hơn, hoặc quay lại sau.
        </p>
        <Link href="/profile" className="t-sub text-primary">
          Xem hồ sơ
        </Link>
      </div>
    );
  }

  return (
    <div className="grid gap-3 sm:grid-cols-2">
      {items.map((s) => (
        <Link key={s.id} href={`/s/${s.share_slug}`} className="c2 press block space-y-2 p-5">
          <div className="flex items-start justify-between gap-2">
            <p className="t-hl">{s.title}</p>
            <span className="t-cap shrink-0 rounded-full bg-secondary px-2.5 py-1 text-secondary-foreground">
              +{s.points} điểm
            </span>
          </div>
          {s.objective && <p className="t-sub line-clamp-2 text-muted-foreground">{s.objective}</p>}
          <p className="t-foot text-muted-foreground">
            {s.minutes} phút · {criteriaText(s.target_criteria)} · Hạn {formatDate(s.deadline)}
          </p>
        </Link>
      ))}
    </div>
  );
}
