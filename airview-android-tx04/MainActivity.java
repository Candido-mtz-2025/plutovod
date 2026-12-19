package com.medialite.airviewsender.tx04;

import android.Manifest;
import android.app.Activity;
import android.app.PendingIntent;
import android.app.StatusBarManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.graphics.drawable.Icon;
import android.media.projection.MediaProjectionConfig;
import android.media.projection.MediaProjectionManager;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;
import android.text.InputType;
import android.view.View;
import android.widget.*;

public final class MainActivity extends Activity {
    private EditText address, pin;
    private Spinner quality,cropMode;
    private LinearLayout manualPanel;
    private final SeekBar[] cropSliders=new SeekBar[4];
    private int selectedCrop=CropMath.AUTO;
    private int[] selectedEdges=new int[4];
    private TextView status;
    private Button start, stop;
    private String host, code;
    private int longSide;
    private boolean awaitingConsent;
    private static final int RECORD=10, CAPTURE=11;
    private final Handler handler=new Handler(Looper.getMainLooper());
    private final Runnable refresh=new Runnable(){public void run(){
        status.setText(CastService.status);
        start.setEnabled(!CastService.running&&!awaitingConsent); stop.setEnabled(CastService.running);
        handler.postDelayed(this,500);
    }};
    private int dp(int x){return Math.round(x*getResources().getDisplayMetrics().density);}
    private TextView label(String s,int size){TextView t=new TextView(this);t.setText(s);t.setTextSize(size);t.setTextColor(0xffeeeeee);return t;}
    private void add(LinearLayout l, View v){LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-1,-2);p.bottomMargin=dp(10);l.addView(v,p);}
    private Button button(LinearLayout l,String name,View.OnClickListener listener){Button b=new Button(this);b.setText(name);b.setOnClickListener(listener);add(l,b);return b;}
    @Override public void onCreate(Bundle b){super.onCreate(b);
        getWindow().setStatusBarColor(Color.BLACK);getWindow().setNavigationBarColor(Color.BLACK);
        ScrollView scroll=new ScrollView(this);scroll.setFillViewport(true);scroll.setBackgroundColor(0xff101010);
        LinearLayout l=new LinearLayout(this);l.setOrientation(1);l.setPadding(dp(24),dp(40),dp(24),dp(30));scroll.addView(l);setContentView(scroll);
        TextView title=label("AirView",32);title.setTypeface(null,1);add(l,title);
        add(l,label("TX04 • Espelhar para o iPad",18));
        status=label(CastService.status,15);add(l,status);
        add(l,label("IP do iPad",14));
        address=new EditText(this);address.setSingleLine(true);address.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_URI);
        address.setText(getSharedPreferences("pairing",0).getString("ip","192.168.15.103"));add(l,address);
        add(l,label("Código de pareamento (só na primeira vez)",14));
        pin=new EditText(this);pin.setSingleLine(true);pin.setInputType(InputType.TYPE_CLASS_NUMBER|InputType.TYPE_NUMBER_VARIATION_PASSWORD);pin.setHint("Código do iPad");pin.setText(getSharedPreferences("pairing",0).getString("pin",""));pin.setFilters(new android.text.InputFilter[]{new android.text.InputFilter.LengthFilter(6)});add(l,pin);
        add(l,label("Qualidade",14));
        quality=new Spinner(this);quality.setAdapter(new ArrayAdapter<String>(this,android.R.layout.simple_spinner_dropdown_item,new String[]{"Leve • 30 FPS (recorte 768×432)","Equilibrado • até 1024 px / 24 FPS","HD • até 1280 px / 24 FPS"}));quality.setSelection(getSharedPreferences("pairing",0).getInt("quality",0));add(l,quality);
        add(l,label("Recorte do vídeo no Xiaomi",17));
        cropMode=new Spinner(this);cropMode.setAdapter(new ArrayAdapter<String>(this,android.R.layout.simple_spinner_dropdown_item,new String[]{"Original (sem recorte)","Automático • remover faixas","Manual • ajustar cada borda"}));
        cropMode.setSelection(getSharedPreferences("pairing",0).getInt("cropMode",CropMath.AUTO));add(l,cropMode);
        manualPanel=new LinearLayout(this);manualPanel.setOrientation(1);add(l,manualPanel);
        String[] names={"Esquerda","Direita","Superior","Inferior"};
        for(int j=0;j<4;j++){
            final String name=names[j];final int idx=j;
            TextView value=label(name+": 0%",14);add(manualPanel,value);
            SeekBar bar=new SeekBar(this);bar.setMax(24);bar.setProgress(getSharedPreferences("pairing",0).getInt("edge"+j,0));cropSliders[idx]=bar;value.setText(name+": "+bar.getProgress()+"%");add(manualPanel,bar);
            bar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){
                public void onProgressChanged(SeekBar s,int v,boolean user){value.setText(name+": "+v+"%");}
                public void onStartTrackingTouch(SeekBar s){} public void onStopTrackingTouch(SeekBar s){}
            });
        }
        manualPanel.setVisibility(cropMode.getSelectedItemPosition()==CropMath.MANUAL?View.VISIBLE:View.GONE);
        cropMode.setOnItemSelectedListener(new AdapterView.OnItemSelectedListener(){
            public void onItemSelected(AdapterView<?> p,View v,int position,long id){manualPanel.setVisibility(position==CropMath.MANUAL?View.VISIBLE:View.GONE);}
            public void onNothingSelected(AdapterView<?> p){}
        });
        add(l,label("Automático detecta bordas fixas em alguns segundos. Manual: ajuste as porcentagens e reinicie a transmissão para aplicar. O vídeo mantém sua proporção.",14));
        start=button(l,"Iniciar espelhamento",v->prepare());
        stop=button(l,"Parar transmissão",v->stopService(new Intent(this,CastService.class)));
        button(l,"Adicionar botão AirView à central",v->addTile());
        button(l,"Esquecer pareamento",v->{getSharedPreferences("pairing",0).edit().remove("pin").apply();pin.setText("");});
        add(l,label("Use a rede Wi-Fi privada. O iPad precisa estar com AirView Android RX03 aberto e preparado. O Android solicita autorização para capturar tela a cada sessão.",14));
        if(b!=null){address.setText(b.getString("address",address.getText().toString()));pin.setText(b.getString("pin",""));quality.setSelection(b.getInt("quality",0));host=b.getString("host");code=b.getString("code");longSide=b.getInt("side",854);awaitingConsent=b.getBoolean("awaiting",false);selectedCrop=b.getInt("selectedCrop",CropMath.AUTO);
            int[] restored=b.getIntArray("selectedEdges");if(restored!=null&&restored.length==4)selectedEdges=restored;
            cropMode.setSelection(b.getInt("cropMode",CropMath.AUTO));for(int j=0;j<4;j++)cropSliders[j].setProgress(b.getInt("edge"+j,0));}
    }
    @Override public void onSaveInstanceState(Bundle out){super.onSaveInstanceState(out);out.putString("address",address.getText().toString());out.putString("pin",pin.getText().toString());out.putInt("quality",quality.getSelectedItemPosition());out.putString("host",host);out.putString("code",code);out.putInt("side",longSide);out.putBoolean("awaiting",awaitingConsent);out.putInt("selectedCrop",selectedCrop);out.putIntArray("selectedEdges",selectedEdges);out.putInt("cropMode",cropMode.getSelectedItemPosition());for(int j=0;j<4;j++)out.putInt("edge"+j,cropSliders[j].getProgress());}
    @Override protected void onResume(){super.onResume();handler.removeCallbacks(refresh);handler.post(refresh);}
    @Override protected void onPause(){handler.removeCallbacks(refresh);super.onPause();}
    private void addTile(){
        if(Build.VERSION.SDK_INT>=33){
            try{
                StatusBarManager manager=getSystemService(StatusBarManager.class);
                if(manager!=null){manager.requestAddTileService(new ComponentName(this,QuickTile.class),"AirView",Icon.createWithResource(this,android.R.drawable.ic_menu_slideshow),getMainExecutor(),result->{Toast.makeText(this,result==StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ADDED||result==StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED?"Atalho AirView disponível":"Edite os atalhos da central e procure AirView",Toast.LENGTH_LONG).show();});return;}
            }catch(RuntimeException ignored){}
        }
        Toast.makeText(this,"Edite os atalhos da central de controle e procure AirView",Toast.LENGTH_LONG).show();
    }
    private static boolean privateIP(String ip){
        if(ip==null||!ip.matches("[0-9]{1,3}(\\.[0-9]{1,3}){3}"))return false;
        String[] p=ip.split("\\.");int[] n=new int[4];for(int i=0;i<4;i++){n[i]=Integer.parseInt(p[i]);if(n[i]>255)return false;}
        return n[0]==10||(n[0]==192&&n[1]==168)||(n[0]==172&&n[1]>=16&&n[1]<=31);
    }
    private void prepare(){
        if(CastService.running||awaitingConsent)return;
        host=address.getText().toString().trim();code=pin.getText().toString().trim();
        if(!privateIP(host)||!code.matches("[0-9]{6}")){Toast.makeText(this,"Confira o IP privado e o código de 6 dígitos",0).show();return;}
        longSide=new int[]{854,1024,1280}[quality.getSelectedItemPosition()];
        selectedCrop=cropMode.getSelectedItemPosition();
        android.content.SharedPreferences.Editor editor=getSharedPreferences("pairing",0).edit().putInt("quality",quality.getSelectedItemPosition()).putInt("cropMode",selectedCrop);
        for(int j=0;j<4;j++){selectedEdges[j]=cropSliders[j].getProgress();editor.putInt("edge"+j,selectedEdges[j]);}editor.apply();
        awaitingConsent=true;
        if(checkSelfPermission(Manifest.permission.RECORD_AUDIO)!=PackageManager.PERMISSION_GRANTED){requestPermissions(new String[]{Manifest.permission.RECORD_AUDIO},RECORD);return;}
        askCapture();
    }
    private void askCapture(){
        try{
            MediaProjectionManager m=(MediaProjectionManager)getSystemService(MEDIA_PROJECTION_SERVICE);
            Intent consent=Build.VERSION.SDK_INT>=34?m.createScreenCaptureIntent(MediaProjectionConfig.createConfigForDefaultDisplay()):m.createScreenCaptureIntent();
            startActivityForResult(consent,CAPTURE);
        }catch(RuntimeException e){awaitingConsent=false;Toast.makeText(this,"Não foi possível abrir a autorização: "+e.getMessage(),Toast.LENGTH_LONG).show();}
    }
    @Override public void onRequestPermissionsResult(int rc,String[] p,int[] g){
        super.onRequestPermissionsResult(rc,p,g);if(rc!=RECORD)return;
        if(g.length>0&&g[0]==PackageManager.PERMISSION_GRANTED)askCapture();else{awaitingConsent=false;Toast.makeText(this,"Autorize o áudio para transmitir",0).show();}
    }
    @Override protected void onActivityResult(int r,int c,Intent data){
        super.onActivityResult(r,c,data);if(r!=CAPTURE)return;awaitingConsent=false;
        if(c!=RESULT_OK||data==null)return;
        if(!privateIP(host)||code==null||!code.matches("[0-9]{6}")){Toast.makeText(this,"Confirme o IP e o código novamente",0).show();return;}
        Intent i=new Intent(this,CastService.class).putExtra("host",host).putExtra("code",code).putExtra("side",longSide).putExtra("cropMode",selectedCrop).putExtra("cropEdges",selectedEdges).putExtra("result",c).putExtra("consent",data);
        try{startForegroundService(i);}catch(RuntimeException e){Toast.makeText(this,"Falha ao iniciar: "+e.getMessage(),Toast.LENGTH_LONG).show();}
    }

    public static final class QuickTile extends TileService {
        @Override public void onStartListening(){super.onStartListening();update();}
        @Override public void onTileAdded(){super.onTileAdded();update();}
        private void update(){
            Tile tile=getQsTile();if(tile==null)return;
            tile.setLabel("AirView");tile.setState(CastService.running?Tile.STATE_ACTIVE:Tile.STATE_INACTIVE);
            tile.setSubtitle(CastService.running?"Parar transmissão":"Espelhar para iPad");tile.updateTile();
        }
        @Override public void onClick(){
            super.onClick();
            if(isLocked()){unlockAndRun(this::activate);return;}activate();
        }
        private void activate(){
            if(CastService.running){
                stopService(new Intent(this,CastService.class));
                Tile t=getQsTile();if(t!=null){t.setState(Tile.STATE_INACTIVE);t.setSubtitle("Encerrando");t.updateTile();}
                return;
            }
            Intent i=new Intent(this,MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_CLEAR_TOP|Intent.FLAG_ACTIVITY_SINGLE_TOP);
            if(Build.VERSION.SDK_INT>=34){
                PendingIntent p=PendingIntent.getActivity(this,2,i,PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT);
                startActivityAndCollapse(p);
            }else startActivityAndCollapse(i);
        }
    }
}
