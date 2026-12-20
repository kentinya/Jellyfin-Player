
import json,sys,time,urllib.request,urllib.parse,pathlib,subprocess
base='http://127.0.0.1:8096/'
auth='MediaBrowser Client="Jellyfin Cinema Smoke", Device="Isolated local test", DeviceId="jfc-qa", Version="1.1.0"'
token=None
def req(path, data=None, method=None, status=(200,204), extra=None):
 headers={'Authorization':auth}
 if token: headers['X-Emby-Token']=token;headers['Authorization']=auth+', Token="'+token+'"'
 if extra:headers.update(extra)
 if data is not None: headers['Content-Type']='application/json'
 r=urllib.request.Request(base+path, None if data is None else json.dumps(data).encode(),headers,method=method)
 try: resp=urllib.request.urlopen(r,timeout=10)
 except urllib.error.HTTPError as e: print('HTTP',e.code,path.split('?')[0],e.read()[:400]);raise
 with resp:
  if resp.status not in status: raise AssertionError((resp.status,path.split('?')[0]))
  raw=resp.read()
  return (resp.status,raw,resp.headers)
class JsonFields(dict):
 def __init__(self, pairs): super().__init__((k.lower(),v) for k,v in pairs)
 def __getitem__(self,k): return super().__getitem__(k.lower())
 def get(self,k,default=None): return super().get(k.lower(),default)
def obj(*a,**k): return json.loads(req(*a,**k)[1] or b'{}',object_pairs_hook=JsonFields)
for attempt in range(40):
 try:
  info=obj('System/Info/Public')
  if not info.get('Version'):
   time.sleep(.5);continue
  req('System/Ping')
  if not info.get('StartupWizardCompleted'): req('Startup/Configuration')
  print('Jellyfin',info['Version'], 'wizard?',info.get('StartupWizardCompleted'));break
 except OSError:time.sleep(.5)
else:raise RuntimeError('server did not start')
if not info.get('StartupWizardCompleted'):
 obj('Startup/Configuration',{'UICulture':'en-US','MetadataCountryCode':'US','PreferredMetadataLanguage':'en'})
 wizard=obj('Startup/User'); print('wizard account exists',bool(wizard))
 obj('Startup/User',{'Name':'smoke','Password':'SmokeOnly37x'})
 obj('Startup/RemoteAccess',{'EnableRemoteAccess':False,'EnableAutomaticPortMapping':False})
 obj('Startup/Complete',{})
login=obj('Users/AuthenticateByName',{'Username':'smoke','Pw':'SmokeOnly37x'})
token=login['AccessToken']; uid=login['User']['Id']
testpath='/tmp/jf37-smoke/fixture'
libraries=obj('Library/VirtualFolders')
if not any(x.get('Name')=='smoke-fixtures' for x in libraries):
 opt={'LibraryOptions':{'Enabled':True,'EnableRealtimeMonitor':False,'EnableInternetProviders':False,
         'PathInfos':[{'Path':testpath}], 'DisabledLocalMetadataReaders':[],
         'MetadataFetchers':[],'ImageFetchers':[]}}
 q=urllib.parse.urlencode({'name':'smoke-fixtures','collectionType':'movies','paths':testpath,'refreshLibrary':'false'})
 obj('Library/VirtualFolders?'+q,opt)
libraries=obj('Library/VirtualFolders')
entry=next(x for x in libraries if x.get('Name')=='smoke-fixtures')
assert testpath in (entry.get('Locations') or []), [entry.get('Name'),entry.get('Locations')]
obj('Library/Refresh',{})
ids={}
want=('CIH264.mp4','CIAV1Single.mp4','CIAV1WebM.webm','CIAV1Main.mp4')
for attempt in range(65):
 query={'Recursive':'true','UserId':uid,'Fields':'Path'}
 parent=entry.get('ItemId')
 if parent:query['ParentId']=parent
 arr=obj('Items?'+urllib.parse.urlencode(query)).get('Items',[])
 by_name={pathlib.Path(n).stem:n for n in want}
 for x in arr:
  if x.get('Path'): ids[pathlib.Path(x['Path']).name]=x['Id']
  if x.get('Name') in by_name:ids[by_name[x['Name']]]=x['Id']
 if all(n in ids for n in want):break
 time.sleep(.65)
print('fixtures indexed',list(ids),'items returned',len(arr),
      'sample names',[x.get('Name') for x in arr[:8]])
assert all(n in ids for n in want)
profile={'Name':'Jellyfin Cinema Android · Original','MaxStreamingBitrate':200000000,'MaxStaticBitrate':200000000,
'DirectPlayProfiles':[{'Type':'Video','Container':'','VideoCodec':'','AudioCodec':''},{'Type':'Audio','Container':'','AudioCodec':''}],'CodecProfiles':[],'TranscodingProfiles':[],'SubtitleProfiles':[]}
for name in ('CIH264.mp4','CIAV1Single.mp4','CIAV1WebM.webm','CIAV1Main.mp4'):
 ident=ids[name]
 q=urllib.parse.urlencode({'UserId':uid,'IsPlayback':'true','StartTimeTicks':0})
 payload={'EnableDirectPlay':True,'EnableDirectStream':False,'EnableTranscoding':False,'AllowVideoStreamCopy':True,'AllowAudioStreamCopy':True,'DeviceProfile':profile}
 info=obj(f'Items/{ident}/PlaybackInfo?'+q,payload)
 candidates=info.get('MediaSources',[])
 print(name,'direct',[(p.get('Container'),p.get('SupportsDirectPlay'),p.get('SupportsDirectStream'),bool(p.get('TranscodingUrl'))) for p in candidates],'error',info.get('ErrorCode'))
 exact=next(x for x in candidates if x.get('SupportsDirectPlay') is True)
 url=f'Videos/{ident}/stream?'+urllib.parse.urlencode({'static':'true','mediaSourceId':exact['Id']})
 s,b,h=req(url,status=(206,),extra={'Range':'bytes=0-511'})
 print('  Range',s,len(b),h.get('Content-Range'));assert b==pathlib.Path(testpath,name).read_bytes()[:512]
 s,b,h=req(url)
 assert b==pathlib.Path(testpath,name).read_bytes()
 out=pathlib.Path('/tmp/jf37-smoke','download-'+name);out.write_bytes(b)
 result=subprocess.check_output(['ffmpeg','-v','error','-i',str(out),'-map','0:v:0','-frames:v','1','-f','framemd5','-'],text=True).splitlines()[-1]
 print('  decoded first frame',result.rsplit(',',1)[-1].strip())
