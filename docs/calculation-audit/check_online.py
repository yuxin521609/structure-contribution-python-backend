import json, urllib.request, urllib.parse, time
results=[]
for metric in ('energy','load'):
 params=dict(metric=metric,granularity='month',anchor='2026-12-01',compare_mode='yoy')
 url='http://127.0.0.1:8000/api/analysis/overview?'+urllib.parse.urlencode(params)
 t=time.monotonic()
 data=json.load(urllib.request.urlopen(url,timeout=120))
 dims={}
 for dim in ('industry','sector','region'):
  d=data[dim]
  dims[dim]={k:d[k] for k in ('total_current','total_compare','total_change','growth_rate','previous_growth_rate','growth_difference_pp')}
  dims[dim]['row_count']=len(d['rows'])
  dims[dim]['sum_contribution_pp']=sum((r['contribution_pp'] or 0) for r in d['rows'])
  dims[dim]['sum_contribution_change_pp']=sum((r['contribution_change_pp'] or 0) for r in d['rows'])
  dims[dim]['first_row']=d['rows'][0] if d['rows'] else None
 results.append(dict(metric=metric,period=data['period'],dimensions=dims,elapsed=round(time.monotonic()-t,3)))
 if metric=='energy':
  cross=json.load(urllib.request.urlopen('http://127.0.0.1:8000/api/analysis/cross?'+urllib.parse.urlencode(params),timeout=120))
  results[-1]['cross_rows']=[dict(code=r['code'],name=r['name'],row_pp=sum(c['value'] for c in r['cells']),overview_pp=next((x['contribution_pp'] for x in data['region']['rows'] if x['code']==r['code']),None)) for r in cross['rows']]
print(json.dumps(results,ensure_ascii=False,indent=2))
