"""Check the release candidate, not the live App Store disclosure."""
import json,plistlib,re,sys
from pathlib import Path
base=Path(__file__).resolve().parents[1]
app=base/'Wishlist'
catalog=json.loads((app/'Localizable.xcstrings').read_text())['strings']
policy=(app/'Views/Settings/PrivacyPolicyView.swift').read_text()
web=(base/'web/privacy.html').read_text()
sql=(base/'supabase/migrations/202612210001_feedback_privacy.sql').read_text()
sections=dict(re.findall(r'\("([^"]+)", "([^"]+)"\)',policy))
for title in ('问题与建议','反馈与删除','反馈保留期限','网络传输与第三方','航班、导航与通知'):
 assert sections[title] in web,title
for lang,unit in catalog[sections['反馈保留期限']]['localizations'].items():
 assert sorted(re.findall(r'\d+',unit['stringUnit']['value']))==['180','180','30','90'],lang
for days in (30,90,180):
 assert sql.count("interval '%d days'"%days)>=2
assert 'userAgent' not in (base/'web/app.js').read_text().split('function openCustomerFeedback()')[1]
manifest=plistlib.loads((app/'Resources/PrivacyInfo.xcprivacy').read_bytes())
key='NSPrivacyCollectedDataType'
assert manifest['NSPrivacyTracking'] is False
declared={d[key]:d for d in manifest[key+'s']}
assert len(declared)==len(manifest[key+'s'])
for name in ['CustomerSupport','PhotosorVideos','UserID','DeviceID','OtherDiagnosticData','PurchaseHistory']:
 entry=declared[key+name]
 assert entry[key+'Linked'] and not entry[key+'Tracking']
 assert entry[key+'Purposes']==[key+'PurposeAppFunctionality']
if len(sys.argv)>1:
 assert plistlib.loads((Path(sys.argv[1])/'PrivacyInfo.xcprivacy').read_bytes())==manifest
print('PASS: feedback policy parity, retention periods, privacy manifest')
