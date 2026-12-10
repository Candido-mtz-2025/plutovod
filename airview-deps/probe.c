/* Offline compatibility probe; no network or persistent credentials. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <openssl/evp.h>
#include <openssl/rand.h>
#include <plist/plist.h>
static int keygen(int type, EVP_PKEY **key) {
    EVP_PKEY_CTX *ctx=EVP_PKEY_CTX_new_id(type,NULL);
    int ok=ctx && EVP_PKEY_keygen_init(ctx)==1 && EVP_PKEY_keygen(ctx,key)==1;
    EVP_PKEY_CTX_free(ctx);return ok;
}
int main(void) {
    int ok=0;
    unsigned char random[32],sig[64],ab[32],ba[32];
    size_t siglen=sizeof(sig),alen=sizeof(ab),blen=sizeof(ba);
    const unsigned char msg[]="AirView offline compatibility probe";
    EVP_PKEY *ed=NULL,*a=NULL,*b=NULL;
    EVP_MD_CTX *s=NULL,*v=NULL;
    EVP_PKEY_CTX *ac=NULL,*bc=NULL;
    plist_t p=NULL,q=NULL;
    char *bin=NULL,*value=NULL;
    uint32_t len=0;
    if(RAND_bytes(random,sizeof(random))!=1) goto done;
    if(!keygen(EVP_PKEY_ED25519,&ed)) goto done;
    s=EVP_MD_CTX_new();v=EVP_MD_CTX_new();
    if(!s||!v||EVP_DigestSignInit(s,NULL,NULL,NULL,ed)!=1||
       EVP_DigestSign(s,sig,&siglen,msg,sizeof(msg))!=1||
       EVP_DigestVerifyInit(v,NULL,NULL,NULL,ed)!=1||
       EVP_DigestVerify(v,sig,siglen,msg,sizeof(msg))!=1) goto done;
    if(!keygen(EVP_PKEY_X25519,&a)||!keygen(EVP_PKEY_X25519,&b))goto done;
    ac=EVP_PKEY_CTX_new(a,NULL);bc=EVP_PKEY_CTX_new(b,NULL);
    if(!ac||!bc||EVP_PKEY_derive_init(ac)!=1||EVP_PKEY_derive_set_peer(ac,b)!=1||
       EVP_PKEY_derive(ac,ab,&alen)!=1||EVP_PKEY_derive_init(bc)!=1||
       EVP_PKEY_derive_set_peer(bc,a)!=1||EVP_PKEY_derive(bc,ba,&blen)!=1||
       alen!=32||blen!=32||memcmp(ab,ba,32))goto done;
    p=plist_new_dict();
    if(!p)goto done;
    plist_dict_set_item(p,"probe",plist_new_string("armv7"));
    plist_to_bin(p,&bin,&len);
    if(!bin||!len)goto done;
    plist_from_bin(bin,len,&q);
    if(!q)goto done;
    plist_get_string_val(plist_dict_get_item(q,"probe"),&value);
    ok=value&&!strcmp(value,"armv7");
done:
    EVP_MD_CTX_free(s);EVP_MD_CTX_free(v);
    EVP_PKEY_CTX_free(ac);EVP_PKEY_CTX_free(bc);
    EVP_PKEY_free(ed);EVP_PKEY_free(a);EVP_PKEY_free(b);
    if(p)plist_free(p);if(q)plist_free(q);
    free(bin);free(value);
    puts(ok?"AIRVIEW_DEPS_RUNTIME_OK":"AIRVIEW_DEPS_RUNTIME_FAILED");
    return ok?0:1;
}
