# RX60 — estabilizacao de audio e fluidez

RX59 modo35: 20 amostras, 29.3465 FPS, 24.30 ms decode, 14.30 ms GPU, 490/616 intervalos normais, nenhum novo stutter >=150ms, 9 skips. A/V invalido em todas; clock fora da faixa 14–112ms (media 61.35). Usuario confirma interrupcao de audio. Modo36 anterior: trafego AAC parou durante 9s, video continuo. Causa exata da falta de trafego nao comprovada.

- Timer de alimentacao 20ms em vez de 40ms; grupos de 4 AAC-ELD 480/44100 = 43.54ms. Sem thread adicional. Aplica volume so quando muda ou falhou. Prefill de 12 pacotes antes de abrir fila (mesmos tres grupos necessarios para iniciar anteriormente).
- Fila drenada e menos de um grupo residual, sem pacote valido >=350ms: descarta apenas residual, fecha fila e aguarda prefill fresco. Nao reinicia a rede/video e nao trata silencio como falha de hardware. aqIdleResets.
- Recuperacao de relogio: 4 de 6 amostras com trafego e callbacks avancando, clock valido >=40ms depois do fim mapeado, fila vazia e ultima ruim. Janela limpa se trafego para. Revalidacao no pump e limites RX59 preservados. aqClockBad agora e contagem na janela.
- UxPlay fixado: buffer RTP espera reenvio enquanto gap tem menos de 12 posicoes; ao ultrapassar limite, pula somente slots ausentes, mantendo todos os payloads disponiveis em ordem. Evita bloqueio ate 256 posicoes. aqRtpSkips contabiliza. Nao gera audio quando sender manda marcador vazio ou deixa de enviar.
- Sem mudanca de video/GPU, codec, memoria virtual ou tamanho de buffers. Perfil35 recomendado para validacao, nao remove perfis. RX59/58 preservadas. Mudancas de audio podem alterar latencia; log de clock e heuristica, nao prova de saida audivel.
- Validacao fisica pendente: teste unico 10 min em modo35 com som, pausa/retorno, confirmar se som retorna sozinho e fluidez perceptiva. Se sender nao envia, reconstruir fila nao pode produzir som. Nao marcar final antes de teste.
