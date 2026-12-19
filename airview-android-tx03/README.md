# AirView TX03
Android 10+ (API 29), compilação com Android SDK 35. Código Java para APK, não instalável diretamente.
A revisão guarda o pareamento após o receptor confirmar o PIN, usa perfil de 24 FPS nas qualidades Equilibrado e HD, e redimensiona o encoder quando a tela muda de orientação. O Android ainda exige a autorização de compartilhamento de tela.
O package com.medialite.airviewsender.tx03 deixa o TX02 instalado como alternativa. Use o RX03 para o código de pareamento persistente.
O workflow.yml contém a configuração de compilação usada no projeto de teste existente; os arquivos Java e manifesto devem ficar na pasta airview-android-tx02 no layout desse repositório. Ainda sem compilação ou validação em aparelho físico nesta revisão.
