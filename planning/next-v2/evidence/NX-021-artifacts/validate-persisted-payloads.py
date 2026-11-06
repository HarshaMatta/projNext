from pathlib import Path
import json, hashlib, collections, importlib.metadata
from jsonschema import Draft202012Validator, FormatChecker
root=Path('/Users/harsha/.codex/worktrees/next-v2-native/projNext')
att=Path('/private/tmp/next-nx021-finish-attachments')
schema_path=root/'planning/next-v2/contracts/openapi.draft.json'
document=json.loads(schema_path.read_text())
schema={'$schema':'https://json-schema.org/draft/2020-12/schema','$ref':'#/components/schemas/LegacyImportRequest','components':document['components']}
validator=Draft202012Validator(schema,format_checker=FormatChecker())
manifest=json.loads((att/'manifest.json').read_text())
files=[]
for test in manifest:
 for item in test['attachments']:
  name=item['suggestedHumanReadableName']
  if not name.startswith('nx021-'):continue
  path=att/item['exportedFileName']; payload=json.loads(path.read_bytes())
  validator.validate(payload)
  counts=collections.Counter(r['entityType'] for r in payload['records'])
  files.append({'name':name,'path':str(path),'sha256':hashlib.sha256(path.read_bytes()).hexdigest(),'record_count':len(payload['records']),'kind_counts':dict(counts),'passed':True})
assert len(files)==4,files
assert sorted(f['record_count'] for f in files)==[5,17,100,100]
report={'source_sha':'08da545dfe778e40a67e75b42e31fedad20bcfb4','source':'XCTest keepAlways exact requestBytes exported from persisted SQLite import journals','schema_path':'planning/next-v2/contracts/openapi.draft.json','schema_sha256':hashlib.sha256(schema_path.read_bytes()).hexdigest(),'schema_ref':'#/components/schemas/LegacyImportRequest','validator':'jsonschema.Draft202012Validator with FormatChecker','jsonschema_version':importlib.metadata.version('jsonschema'),'service_calls':False,'files':files,'passed':True}
(att/'schema-report.json').write_text(json.dumps(report,indent=2)+'\n')
print(json.dumps(report,indent=2))
