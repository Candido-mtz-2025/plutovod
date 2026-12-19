#include "Recovery.h"
#include <assert.h>
int main(void){
 assert(should_retry(1,0,0));assert(!should_retry(0,0,0));assert(!should_retry(1,1,0));assert(!should_retry(1,0,1));
 assert(recoverable_error(-1001));assert(!recoverable_error(-1200));
 assert(resume_point(10,100)>9);assert(resume_point(10,0)==0);
 assert(!buffer_gate(2,5,1,100));assert(buffer_gate(5,5,1,100));assert(buffer_gate(2,15,3,100));assert(buffer_gate(2,15,1,2));return 0;
}
