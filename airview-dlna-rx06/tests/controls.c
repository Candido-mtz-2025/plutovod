#include "MediaControls.h"
#include <assert.h>
int main(void){
 assert(safe_seek(-8,100)==0);assert(safe_seek(108,100)==100);assert(safe_seek(35,100)==35);
 assert(safe_seek(20,0)<0);assert(safe_seek(NAN,100)<0);
 assert(safe_volume(-3)==0);assert(safe_volume(104)==100);assert(safe_volume(56.6)==57);return 0;
}
