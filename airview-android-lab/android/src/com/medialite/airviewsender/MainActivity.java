package com.medialite.airviewsender;

import android.Manifest;
import android.app.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.media.projection.MediaProjectionManager;
import android.os.Bundle;
import android.text.InputType;
import android.view.*;
import android.widget.*;

public class MainActivity extends Activity {
    private EditText address, pin;
    private Spinner quality;
    private TextView status;
    private Button start, stop;
    private String host, code;
    private int longSide;
    private static final int RECORD=10, CAPTURE=11;
    private final android.os.Handler handler=new android.os.Handler();
    private final Runnable refresh=new Runnable(){public void run(){
        status.setText(CastService.status);
        start.setEnabled(!CastService.running); stop.setEnabled(CastService.running);
        handler.postDelayed(this,500);
    }};
    private int dp(int x){return Math.round(x*getResources().getDisplayMetrics().density);}
    private TextView label(String s,int size){TextView t=new TextView(this);t.setText(s);t.setTextSize(size);t.setTextColor(0xffeeeeee);return t;}
    private void add(LinearLayout l, View v){LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-1,-2);p.bottomMargin=dp(12);l.addView(v,p);}
    @Override public void onCreate(Bundle b){super.onCreate(b);
        getWindow().setStatusBarColor(Color.BLACK);getWindow().setNavigationBarColor(Color.BLACK);
        ScrollView scroll=new ScrollView(this);scroll.setBackgroundColor(0xff101010);
        LinearLayout l=new LinearLayout(this);l.setOrientation(1);l.setPadding(dp(24),dp(24),dp(24),dp(24));scroll.addView(l);setContentView(scroll);
        TextView title=label("AirView TX",32);title.setTypeface(null,1);add(l,title);
        add(l,label("Espelhar para o iPad",18));
        status=label("",15);add(l,status);
        add(l,label("IP do iPad",14));
        address=new EditText(this);address.setSingleLine(true);address.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_URI);
        address.setText(getPreferences(0).getString("ip","192.168.15.103"));add(l,address);
        add(l,label("Código exibido no receptor Android",14));
        pin=new EditText(this);pin.setSingleLine(true);pin.setInputType(InputType.TYPE_CLASS_NUMBER);pin.setFilters(new android.text.InputFilter[]{new android.text.InputFilter.LengthFilter(6)});add(l,pin);
        add(l,label("Qualidade",14));
        quality=new Spinner(this);quality.setAdapter(new ArrayAdapter<String>(this,android.R.layout.simple_spinner_dropdown_item,new String[]{"Leve • até 854 px / 30 FPS","HD • até 1280 px / 30 FPS"}));add(l,quality);
        start=new Button(this);start.setText("Iniciar espelhamento");start.setOnClickListener(v->prepare());add(l,start);
        stop=new Button(this);stop.setText("Parar transmissão");stop.setOnClickListener(v->stopService(new Intent(this,CastService.class)));add(l,stop);
        add(l,label("Imagem e áudio interno. Mantenha ambos na mesma rede Wi-Fi privada. Conteúdo protegido pode aparecer preto ou sem som.",14));
        add(l,label("Versão experimental • mantenha o receptor aberto no iPad.",12));
    }
    @Override protected void onResume(){super.onResume();handler.removeCallbacks(refresh);handler.post(refresh);}
    @Override protected void onPause(){handler.removeCallbacks(refresh);super.onPause();}
    private void prepare(){
        host=address.getText().toString().trim();code=pin.getText().toString().trim();
        if(!host.matches("[0-9]{1,3}(\\.[0-9]{1,3}){3}")||!code.matches("[0-9]{6}")){Toast.makeText(this,"Confira o IP e o código de 6 dígitos",0).show();return;}
        String[] parts=host.split("\\.");for(String p:parts)if(Integer.parseInt(p)>255){Toast.makeText(this,"IP inválido",0).show();return;}
        longSide=quality.getSelectedItemPosition()==0?854:1280;
        getPreferences(0).edit().putString("ip",host).apply();
        if(checkSelfPermission(Manifest.permission.RECORD_AUDIO)!=PackageManager.PERMISSION_GRANTED){requestPermissions(new String[]{Manifest.permission.RECORD_AUDIO},RECORD);return;}
        askCapture();
    }
    private void askCapture(){startActivityForResult(((MediaProjectionManager)getSystemService(MEDIA_PROJECTION_SERVICE)).createScreenCaptureIntent(),CAPTURE);}
    @Override public void onRequestPermissionsResult(int rc,String[] p,int[] g){super.onRequestPermissionsResult(rc,p,g);if(rc==RECORD&&g.length>0&&g[0]==PackageManager.PERMISSION_GRANTED)askCapture();else Toast.makeText(this,"Autorize o áudio para transmitir",0).show();}
    @Override protected void onActivityResult(int r,int c,Intent data){super.onActivityResult(r,c,data);if(r!=CAPTURE||c!=RESULT_OK||data==null)return;
        Intent i=new Intent(this,CastService.class).putExtra("host",host).putExtra("code",code).putExtra("side",longSide).putExtra("result",c).putExtra("consent",data);
        startForegroundService(i);
    }
}
