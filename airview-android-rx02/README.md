# AirView Android RX02 — receptor experimental para iPad 1

**Estado:** projeto-fonte novo, independente do AirView RX66 (iPhone/AirPlay).
O protocolo e as filas foram testados em Linux. Não contém um binário iOS
compilado: SDK iOS 5.1/compilador ARMv7 e aparelho físico não estavam disponíveis
no ambiente de desenvolvimento. Não instalar o código-fonte como se fosse .app.

## Arquitetura

Xiaomi → AirView TX02 (APK original, versão 0.2) → Wi-Fi local/TCP AVX1 →
AirView Android RX02 (app distinto, iOS 5.1.1/ARMv7).

- O renderizador, ponte AVC, recorte automático, zoom e menu de tela cheia foram
  reaproveitados do código enviado do RX66. Os arquivos originais ficam intactos.
- Recepção TCP com endereço Wi-Fi privado específico e mesma sub-rede, PIN
  aleatório obrigatório de seis dígitos, sessão única, até cinco tentativas
  inválidas, prazo de espera de dois minutos e cancelamento do socket.
- Vídeo H.264 Annex B, com validação de dimensões e tamanho antes da decodificação.
  O núcleo existente continua validando SPS/PPS e aguardando IDR.
- Áudio PCM estéreo 48 kHz, 16 bits, blocos de 20 ms; fila circular de oito
  blocos e três buffers AudioQueue. Overflow descarta os blocos PCM mais antigos;
  underrun gera silêncio temporário. Reativar som não reinicia a sessão de vídeo.
- Contador FPS e indicação de pacotes, erros de áudio, tela cheia, zoom e
  controles de brilho/volume do RX66. Limite de apresentação local de 30 FPS,
  sujeito à capacidade do iPad e aos limites do renderizador RX66.
- Fecha sessão ao sair do app, ao receber aviso de memória ou ao desconectar.
  Para reconectar, pressione Preparar receptor e use o novo PIN.

## Compilação

Usar a mesma infraestrutura que produziu o RX66, com SDK histórico autorizado
iOS 5.1 e toolchain que suporte ARMv7 e o linker Mach-O para iOS 5.1.
O script usa as bibliotecas do sistema e os símbolos privados de VideoToolbox
já usados pelo RX66; não integra UxPlay/OpenSSL porque não recebe AirPlay.

    RUNNER_TEMP=/caminho/temporario bash airview-android-rx02/ci/build-ipad.sh

Saída prevista, SOMENTE depois que o script compilar e vincular com sucesso:

    out-rx02/AirViewAndroidRX.app/
    out-rx02/AirView-Android-RX02.app.tar.gz

O script usa o ldid SHA-1 fixado no workflow RX01. ARMv7 e
MinimumOSVersion do Info.plist não garantem que símbolos históricos sejam
compatíveis em execução. Conferir o binário e usar o mesmo procedimento
autorizado de instalação do RX66. Não substituir o RX66.

## Como testar no iPad e Xiaomi depois de compilar

1. Mantenha o RX66 instalado, mas fechado. Abra o AirView Android RX02.
2. Conecte iPad e Xiaomi à mesma rede Wi-Fi privada, sem isolamento de clientes.
3. Toque em **Preparar receptor** no iPad. Anote o IP e PIN de seis dígitos.
4. Abra o AirView TX02 no Xiaomi. Informe IP/PIN, escolha **Leve** (854 px no
   maior lado, 30 FPS) e autorize tela e áudio conforme solicitado pelo Android.
5. Reproduza um vídeo local não protegido com fala, som e movimento por 10 min.
   Confira imagem, FPS, estabilidade, diferença perceptível áudio/vídeo e descartes
   PCM. Toque na imagem para tela cheia; teste zoom, brilho, volume e Reativar som.
6. Pare a transmissão, prepare novo código e reconecte. Depois experimente HD
   (1280 px no maior lado, 30 FPS) e compare com Leve. Se houver falha de memória,
   volte ao perfil Leve. O perfil TX escolhe resolução; RX02 não força Full HD.
7. Repita com o celular na horizontal e na vertical, iniciando nova sessão em
   cada orientação. Rotação durante a transmissão depende de correção do TX.
8. Teste PIN incorreto, Wi-Fi interrompido e fechamento do TX. Não há gravação
   local de tela, som ou PIN. Informe o estado exibido e FPS caso algo falhe.

## Protocolo AVX1 (extraído do bytecode do APK fornecido)

Inteiros em big-endian via Java DataOutputStream; PCM bruto em little-endian.
TCP 48970. Sem Bonjour ou Miracast neste caminho.

| Campo inicial | Tamanho |
| --- | --- |
| ASCII AVX1 | 4 bytes |
| PIN ASCII decimal | 6 bytes |
| largura | uint32 |
| altura | uint32 |

Receptor responde 1 byte: 1 para aceitação, 0 para recusa. Pacotes:

| Campo | Tamanho |
| --- | --- |
| tipo (1 H.264, 2 PCM) | uint32 |
| comprimento do payload | uint32 |
| PTS do transmissor em microssegundos | uint64 |
| payload | comprimento indicado |

O TX usa PTS 1 para CSD/SPS/PPS, não uma imagem com timestamp real. O RX
normaliza PTS de vídeo para nanossegundos relativos à sessão. Não calcula
latência absoluta subtraindo relógios de dispositivos diferentes.
O TX02 envia 3840 bytes PCM por pacote (960 frames estéreo de 16 bits a 48 kHz).
O RX limita vídeo a 2 MiB por pacote e recusa dimensões maiores que a classe
720p (1280×720 ou orientação inversa, alinhadas a 16 conforme o TX).
A entrada não é criptografada: o código protege contra conexão casual, mas não
contra interceptação/ataques de alguém com acesso à rede. Use rede privada
confiável, nunca encaminhe a porta pela internet.

## Limitações e próximas revisões

- O APK original não foi alterado; fonte Java/Gradle não foi fornecida.
  Se o TX02 não conseguir capturar áudio, pode encerrar a transmissão toda.
  Corrigir para continuar somente com vídeo; não contornar proteção de conteúdo.
- Orientação e resolução são fixas durante a sessão TX02. Implementar resize
  do VirtualDisplay/encoder e renegociação de parâmetros no transmissor.
- Esta versão recebe os dois fluxos na mesma conexão TCP e decodifica vídeo
  no worker de rede. Pode sofrer espera por vídeo pesado ou Wi-Fi ruim.
  Medir antes de mudar; evoluir fila de vídeo com recuperação em IDR e fluxo
  de áudio independente em uma revisão coordenada de ambos os apps.
- O áudio segue a chegada dos blocos PCM e a fila do hardware; ainda não há
  sincronização A/V ponta a ponta por relógio compartilhado. O ajuste de
  atraso de vídeo do RX66 é reaproveitado, não promete eliminar todos os desvios.
- A sessão requer permissão de MediaProjection a cada início pelo Android.
  Aplicativos que bloqueiam captura de áudio/vídeo não serão espelhados.
- Não há compilação nem execução no iOS nesta entrega. A compatibilidade
  real com VideoToolbox, AudioQueue e o iPad 1 depende da validação física.
- Revisar licenças do código reaproveitado antes de distribuição pública.
  Este pacote contém o código de vídeo e ícones fornecidos pelo usuário
  (RX66), e código novo de transporte/PCM/interface.

## Testes reproduzíveis

    ./test-linux.sh

Regressão: ponte AVC e dimensões SPS, recorte, cadência e catch-up do RX66.
Novo: validação de PIN, dimensões e PTS, tipos/tamanhos de pacote, limites e
ordem da fila PCM. Integração local por TCP com handshake/header fragmentado,
PIN errado, dados de vídeo e áudio de exemplo, tamanho abusivo, encerramento
com handshake incompleto e bloqueio após cinco tentativas. O loopback é
permitido no teste apenas via wrapper de linker GNU, não no código de produção.
Não é teste do APK real ou do decodificador privado de hardware.

## GitHub Actions
Na branch airview-android-rx02-lab, o workflow AirView Android RX02 executa os testes e usa ci/build-ipad.sh com o toolchain fixado do RX01. Artefato esperado: airview-android-rx02, contendo AirView-Android-RX02.app.tar.gz. O binário e a arquitetura devem ser conferidos antes de instalar. Não requer modificar a branch principal nem as branches originais.
