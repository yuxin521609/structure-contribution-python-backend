"""只读复核：使用当前后端函数验证公式、时间边界，输出实际与文档预期。

在后端仓库根目录运行：.venv/Scripts/python.exe docs/calculation-audit/check_calculations.py
本脚本不修改数据库，不把已知偏差作为通过验收的测试。
"""
import json
import sys
from datetime import date
from decimal import Decimal
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from app.modules.analysis.service import _rate
from app.modules.common.periods import apply_compare_mode, build_periods


def period_pair(p):
    return [p.start.isoformat(), p.end.isoformat()]


cases = []
values = [Decimal(x) for x in ('15.23', '290.54', '158.79', '117.66')]
base = Decimal('8840.84')
growth = _rate(sum(values), base)
contributions = [_rate(v, base) for v in values]
cases.append({
    'case': '文档5.4算例：实际后端公式',
    'growth_rate': str(growth),
    'contribution_pp': [str(c) for c in contributions],
    'contribution_sum_equals_growth': abs(sum(contributions) - growth) < Decimal('1e-20'),
    'contribution_rate_sum': str(sum(_rate(v, sum(values)) for v in values)),
})

as_of = date(2026, 12, 17)
p = build_periods('week', date(2026, 10, 19), as_of=as_of)
cases.append({'case': '周同比', 'actual': period_pair(p.compare), 'document_expected': ['2025-10-20', '2025-10-26']})

p = apply_compare_mode(build_periods('month', date(2026, 2, 1), as_of=as_of), 'mom', as_of=as_of)
cases.append({'case': '完整2月的环比', 'actual': period_pair(p.compare), 'document_expected': ['2026-01-01', '2026-01-31']})

p = apply_compare_mode(build_periods('month', date(2026, 10, 1), as_of=as_of), 'custom', date(2026, 7, 1), as_of=as_of)
cases.append({'case': '10月自定义对比7月的上期参照', 'actual_previous': period_pair(p.previous), 'actual_previous_compare': period_pair(p.previous_compare), 'document_expected_previous': ['2026-09-01', '2026-09-30'], 'document_expected_previous_compare': ['2026-06-01', '2026-06-30']})

try:
    p = build_periods('day', date(2024, 2, 29), as_of=as_of)
    actual = period_pair(p.compare)
except ValueError as exc:
    actual = str(exc)
cases.append({'case': '闰日同比', 'actual': actual, 'document_expected': ['2023-02-28', '2023-02-28']})

p = build_periods('range', date(2024, 2, 28), range_end=date(2024, 3, 1), as_of=as_of)
cases.append({'case': '跨闰日多日同比保持3天', 'actual': period_pair(p.compare), 'document_expected': ['2023-02-28', '2023-03-02']})

p = apply_compare_mode(build_periods('month', date(2026, 10, 1), as_of=as_of), 'custom', date(2026, 11, 1), as_of=as_of)
cases.append({'case': '自定义选择统计周期之后', 'actual_accepted_compare': period_pair(p.compare), 'document_expected': '拒绝，必须选择统计周期之前'})

try:
    build_periods('dekad', date(2026, 10, 1), as_of=as_of)
    actual = 'accepted'
except ValueError as exc:
    actual = str(exc)
cases.append({'case': '旬粒度', 'actual': actual, 'document_expected': '10月上旬：2026-10-01至2026-10-10'})

print(json.dumps(cases, ensure_ascii=False, indent=2))
