import subprocess, sys, socket, http.client, xml.etree.ElementTree as ET
p=subprocess.Popen([sys.argv[1]],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
try:
 port=int(p.stdout.readline())
 def request(method,path,body=None,headers={}):
  c=http.client.HTTPConnection('127.0.0.1',port,timeout=4)
  c.request(method,path,body,headers);r=c.getresponse();result=(r.status,r.read(),dict(r.getheaders()));c.close();return result
 def soap(service,action,body='',expected=200):
  name={'avt':'AVTransport','rc':'RenderingControl','cm':'ConnectionManager'}[service]
  result=request('POST','/'+service+'/control','<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><u:'+action+' xmlns:u="urn:schemas-upnp-org:service:'+name+':1">'+body+'</u:'+action+'></s:Body></s:Envelope>',{'SOAPACTION':'"urn:schemas-upnp-org:service:'+name+':1#'+action+'"','Content-Type':'text/xml'})
  assert result[0]==expected,result;ET.fromstring(result[1]);return result[1]
 for path in ('device','avt','rc','cm'):
  r=request('GET','/'+path+'.xml');assert r[0]==200;root=ET.fromstring(r[1]);assert len(root)>0
 assert b'AirView DLNA RX03 - iPad' in request('GET','/device.xml')[1]
 s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM);s.settimeout(4)
 s.sendto(b'M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: "ssdp:discover"\r\nMX: 1\r\nST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n\r\n',('127.0.0.1',1900))
 r=s.recv(4096);assert b'HTTP/1.1 200 OK' in r and f'127.0.0.1:{port}/device.xml'.encode() in r;s.close()
 soap('avt','Play',expected=500)
 soap('avt','SetAVTransportURI','<CurrentURI>file:///etc/passwd</CurrentURI>',expected=500)
 soap('avt','SetAVTransportURI','<CurrentURI>http://example.test/video.m3u8?a=1&amp;b=2</CurrentURI>')
 assert b'a=1&amp;b=2' in soap('avt','GetMediaInfo')
 soap('avt','Play');assert b'TRANSITIONING' in soap('avt','GetTransportInfo')
 soap('avt','Pause');assert b'PAUSED_PLAYBACK' in soap('avt','GetTransportInfo')
 soap('avt','Seek','<Target>00:01:23</Target>');assert b'00:01:23' in soap('avt','GetPositionInfo')
 soap('avt','Stop');assert b'STOPPED' in soap('avt','GetTransportInfo')
 soap('rc','SetVolume','<DesiredVolume>42</DesiredVolume>');assert b'>42<' in soap('rc','GetVolume')
 soap('rc','SetMute','<DesiredMute>1</DesiredMute>');assert b'>1<' in soap('rc','GetMute')
 assert b'video/mp4' in soap('cm','GetProtocolInfo')
 soap('avt','Unknown',expected=500)
 cb=socket.socket();cb.bind(('127.0.0.1',0));cb.listen(1);cb.settimeout(4)
 r=request('SUBSCRIBE','/avt/event',headers={'CALLBACK':f'<http://127.0.0.1:{cb.getsockname()[1]}/notify>','NT':'upnp:event','TIMEOUT':'Second-300'})
 assert r[0]==200,r
 conn,_=cb.accept();conn.settimeout(3);data=b''
 while True:
  chunk=conn.recv(4096)
  if not chunk:break
  data+=chunk
 conn.close();cb.close();assert b'NOTIFY /notify' in data and b'LastChange' in data
 assert request('UNSUBSCRIBE','/avt/event',headers={'SID':r[2]['SID']})[0]==200
 print('PASS: SSDP, XML, HTTP, SOAP, playback control, volume/mute, event subscription.')
finally:
 p.stdin.write('\n');p.stdin.flush();p.wait(timeout=8)
