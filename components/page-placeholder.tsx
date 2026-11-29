export function PagePlaceholder({ title, description, task, owner }: { title: string; description: string; task: string; owner: string }) {
  return (
    <section className="flex flex-col gap-2 rounded-2xl bg-card p-5">
      <h1 className="t-t2">{title}</h1>
      <p className="t-sub c2">{description}</p>
      <span className="inline-flex h-6 w-fit items-center rounded-full bg-secondary px-2 text-[12px] font-medium text-secondary-foreground">
        Trang trống · {task} · Phụ trách: {owner}
      </span>
    </section>
  );
}
