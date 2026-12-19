# RX03 + TX03
Revisão experimental do espelhamento Android para iPad iOS 5.1.1.
- Recorte automático de bordas assimétricas (inclusive faixas coloridas), confirmado em três amostras; pode precisar de 1–2 s de vídeo com conteúdo variado.
- Ajuste proporcional à viewport em qualquer resolução, GPU ou UIImage, tela cheia no primeiro quadro. Dois toques alternam ajuste proporcional e preenchimento com recorte; pinça permite zoom manual.
- PIN aleatório persistente, salvo no iPad; o aplicativo TX03 guarda IP e PIN após handshake aceito. Novo código no iPad revoga o antigo. Esquecer pareamento no Android limpa o PIN. Use exclusivamente rede local privada confiável: AVX1 continua sem criptografia.
- TX03 transmite Leve (até 854 px / 30 FPS), Equilibrado (até 1024 px / 24 FPS) e HD (até 1280 px / 24 FPS); valores são metas de encoder. A resolução real depende da tela e do arredondamento para blocos de 16 pixels. TX03 redimensiona o encoder e VirtualDisplay ao detectar mudança nas dimensões, sem pedir outra sessão de MediaProjection.
- A autorização de captura do Android permanece obrigatória; não é o PIN do AirView.
- TX03 tem identificador distinto por causa da assinatura de teste gerada em cada build, para coexistir com o TX02 antigo.
- RX03 mantém identificador e nome de binário iOS para atualizar RX02 sem interferir com RX66.

## Testes
Executar: ./test-linux.sh. A geometria simula 848×384 e 1280×576, borda colorida unilateral, escurecimento e ajuste da tela inteira. Inclui regressões anteriores de AVC, TCP, PCM e FPS.
Ainda é necessária a compilação com SDK iOS 5.1 e Android SDK 35 e a validação física de vídeo, som, orientação, FPS e pareamento. Não instalar projeto-fonte como se fosse aplicativo.
