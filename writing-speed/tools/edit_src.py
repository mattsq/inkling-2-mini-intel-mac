import csv
from collections import defaultdict
from datetime import datetime


def load_rows(path):
    rows = []
    with open(path, newline="") as f:
        reader = csv.DictReader(f)
        for row in reader:
            rows.append({
                "date": datetime.strptime(row["date"], "%Y-%m-%d"),
                "description": row["description"].strip(),
                "amount": float(row["amount"]),
                "category": row.get("category", "").strip() or "uncategorised",
            })
    return rows


def monthly_totals(rows):
    totals = defaultdict(float)
    for row in rows:
        key = row["date"].strftime("%Y-%m")
        totals[key] += row["amount"]
    return dict(sorted(totals.items()))


def category_totals(rows):
    totals = defaultdict(float)
    for row in rows:
        totals[row["category"]] += row["amount"]
    return dict(sorted(totals.items(), key=lambda kv: -kv[1]))


def largest_transactions(rows, n=5):
    return sorted(rows, key=lambda r: r["amount"], reverse=True)[:n]


def print_report(rows):
    print("Monthly totals")
    for month, total in monthly_totals(rows).items():
        print(f"  {month}: {total:10.2f}")
    print()
    print("By category")
    for category, total in category_totals(rows).items():
        print(f"  {category:20s} {total:10.2f}")
    print()
    print("Largest transactions")
    for row in largest_transactions(rows):
        day = row["date"].strftime("%d %b %Y")
        print(f"  {day}  {row['description'][:30]:30s} {row['amount']:10.2f}")


if __name__ == "__main__":
    import sys
    print_report(load_rows(sys.argv[1]))
