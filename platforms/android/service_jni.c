#include <jni.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include "_cgo_export.h"

static JavaVM *vm;
static jobject service;
static pthread_mutex_t service_lock = PTHREAD_MUTEX_INITIALIZER;
static jmethodID open_tun,protect_socket,availability_network,foreground,state_changed;

static JNIEnv *environment(int *attached){
    JNIEnv *env=NULL;*attached=0;
    if((*vm)->GetEnv(vm,(void **)&env,JNI_VERSION_1_6)!=JNI_OK){
        if((*vm)->AttachCurrentThread(vm,&env,NULL)!=JNI_OK)return NULL;
        *attached=1;
    }return env;
}
JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM *machine,void *reserved){(void)reserved;vm=machine;return JNI_VERSION_1_6;}
JNIEXPORT jboolean JNICALL Java_io_tungo_vpn_TunGoVpnService_nativeStart(JNIEnv *env,jobject self,jstring root){
    pthread_mutex_lock(&service_lock);
    if(!service){
        service=(*env)->NewGlobalRef(env,self);jclass cls=(*env)->GetObjectClass(env,self);
        open_tun=(*env)->GetMethodID(env,cls,"openTun","(Ljava/lang/String;)I");
        protect_socket=(*env)->GetMethodID(env,cls,"protectSocket","(I)Z");
        availability_network=(*env)->GetMethodID(env,cls,"availabilityNetworkHandle","(Ljava/lang/String;)J");
        foreground=(*env)->GetMethodID(env,cls,"setActive","(Z)V");
        state_changed=(*env)->GetMethodID(env,cls,"setState","(Ljava/lang/String;)V");(*env)->DeleteLocalRef(env,cls);
    }
    pthread_mutex_unlock(&service_lock);
    const char *path=(*env)->GetStringUTFChars(env,root,NULL);
    int ok=path?TungoAndroidStart((char *)path):0;
    if(path)(*env)->ReleaseStringUTFChars(env,root,path);
    return ok?JNI_TRUE:JNI_FALSE;
}
JNIEXPORT void JNICALL Java_io_tungo_vpn_TunGoVpnService_nativeStop(JNIEnv *env,jobject self){
    (void)self;
    TungoAndroidStop();
    pthread_mutex_lock(&service_lock);
    if(service){(*env)->DeleteGlobalRef(env,service);service=NULL;}
    pthread_mutex_unlock(&service_lock);
}
JNIEXPORT void JNICALL Java_io_tungo_vpn_TunGoVpnService_nativeDisconnect(JNIEnv *env,jobject self){(void)env;(void)self;TungoAndroidDisconnect();}
int platform_open_tun(const char *configuration){
    int attached;JNIEnv *env=environment(&attached);if(!env)return -1;
    jstring text=(*env)->NewStringUTF(env,configuration);int fd=(*env)->CallIntMethod(env,service,open_tun,text);(*env)->DeleteLocalRef(env,text);
    if((*env)->ExceptionCheck(env)){(*env)->ExceptionClear(env);fd=-1;}
    if(attached)(*vm)->DetachCurrentThread(vm);return fd;
}
int platform_protect(int fd){
    int attached;JNIEnv *env=environment(&attached);if(!env)return 0;
    int ok=(*env)->CallBooleanMethod(env,service,protect_socket,fd);
    if((*env)->ExceptionCheck(env)){(*env)->ExceptionClear(env);ok=0;}
    if(attached)(*vm)->DetachCurrentThread(vm);return ok;
}
int64_t platform_availability_network(const char *source){
    // Shared with availability.go: -1 is a JNI failure, -2 means no service.
    int attached;JNIEnv *env=environment(&attached);if(!env)return -1;
    pthread_mutex_lock(&service_lock);
    jobject current=service?(*env)->NewLocalRef(env,service):NULL;
    jmethodID lookup=availability_network;
    pthread_mutex_unlock(&service_lock);
    jlong network=current?-1:-2;
    if(current){
        jstring address=lookup?(*env)->NewStringUTF(env,source):NULL;
        if(address){
            network=(*env)->CallLongMethod(env,current,lookup,address);
            (*env)->DeleteLocalRef(env,address);
        }
        (*env)->DeleteLocalRef(env,current);
    }
    if((*env)->ExceptionCheck(env)){(*env)->ExceptionClear(env);network=-1;}
    if(attached)(*vm)->DetachCurrentThread(vm);
    return network;
}
void platform_foreground(int active){
    int attached;JNIEnv *env=environment(&attached);if(!env)return;
    (*env)->CallVoidMethod(env,service,foreground,active?JNI_TRUE:JNI_FALSE);
    if((*env)->ExceptionCheck(env))(*env)->ExceptionClear(env);
    if(attached)(*vm)->DetachCurrentThread(vm);
}
void platform_state(const char *state){
    int attached;JNIEnv *env=environment(&attached);if(!env)return;
    jstring text=(*env)->NewStringUTF(env,state);
    if(text){(*env)->CallVoidMethod(env,service,state_changed,text);(*env)->DeleteLocalRef(env,text);}
    if((*env)->ExceptionCheck(env))(*env)->ExceptionClear(env);
    if(attached)(*vm)->DetachCurrentThread(vm);
}
