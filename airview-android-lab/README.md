# AirView TX / Android RX 01 (experimental)
Xiaomi / Android 10+ → iPad 1 com iOS 5.1.1 e jailbreak. Duas aplicações, sem substituir a RX66 AirPlay.

- O Android pede autorização do Android para captura de tela e áudio interno; apps que proíbem a captura e conteúdo protegido não são contornados.
- Na primeira conexão, usar a qualidade Leve (até 854 pixels, alvo 30 FPS) e depois HD. A geometria segue a orientação inicial da tela; se quiser mudar a orientação, parar e reconectar.
- Ambos na mesma rede Wi-Fi privada. O receptor abre uma porta TCP 48970 apenas enquanto preparado, mostra IP e PIN de seis dígitos aleatório, aceita um cliente. A sessão não é criptografada; não exponha essa porta à internet nem use em rede pública.
- H.264 AVC Baseline, PCM estéreo 48 kHz; sem garantia de sincronismo até teste real. O vídeo reaproveita as rotinas RX66 de apresentação, mas a captura e o transporte são experimentais.
- O APK de teste é assinado com chave de teste criada no CI. Atualizações futuras podem exigir desinstalar apenas o TX de teste.
- Instalação no iPad: copiar o tar.gz para /var/mobile e executar como root:
  mkdir -p /var/mobile/airview-android-rx01
  tar -xzmf /var/mobile/AirView-Android-RX01.tar.gz -C /var/mobile/airview-android-rx01
  cp -R /var/mobile/airview-android-rx01/AirViewAndroid.app /Applications/
  chown -R root:wheel /Applications/AirViewAndroid.app
  chmod 755 /Applications/AirViewAndroid.app/AirViewAndroid
  killall SpringBoard
- Abra AirView Android no iPad, prepare a conexão, informe IP e código no TX, selecione Leve, toque Iniciar e autorize. Para testar, use vídeo local sem DRM e avalie som/fluidez por alguns minutos.
