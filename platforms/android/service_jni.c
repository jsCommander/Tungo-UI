#include <jni.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include "_cgo_export.h"

static JavaVM *vm;
JNIEXPORT jint JNICALL Java_io_tungo_vpn_TunGoVpnService_nativeNetwork(JNIEnv *env,jobject self,jlong handle){
    return TungoAndroidNetwork(handle);
}
JNIEXPORT void JNICALL Java_io_tungo_vpn_TunGoVpnService_nativePower(JNIEnv *env,jobject self,jboolean sleeping){
    (void)env;(void)self;
    TungoAndroidPower(sleeping);
}
static jobject service;
static pthread_mutex_t service_lock = PTHREAD_MUTEX_INITIALIZER;
static jmethodID open_tun,protect_socket,foreground,state_changed,initialize_platform;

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
        foreground=(*env)->GetMethodID(env,cls,"setActive","(Z)V");
        initialize_platform=(*env)->GetMethodID(env,cls,"initializePlatform","()Z");
        state_changed=(*env)->GetMethodID(env,cls,"setState","(Ljava/lang/String;)V");(*env)->DeleteLocalRef(env,cls);
    }
    pthread_mutex_unlock(&service_lock);
    const char *path=(*env)->GetStringUTFChars(env,root,NULL);
    int ok=path?TungoAndroidStart((char *)path):0;
    if(path)(*env)->ReleaseStringUTFChars(env,root,path);
    return ok?JNI_TRUE:JNI_FALSE;
}
JNIEXPORT void JNICALL Java_io_tungo_vpn_TunGoVpnService_nativeEvent(JNIEnv *env,jobject self,jstring message,jboolean warning,jstring origin){
    (void)self;
    const char *text=(*env)->GetStringUTFChars(env,message,NULL);
    if(text){
        const char *label=origin?(*env)->GetStringUTFChars(env,origin,NULL):NULL;
        if(!origin || label) TungoAndroidEvent((char *)text,warning,(char *)label);
        if(label) (*env)->ReleaseStringUTFChars(env,origin,label);
        (*env)->ReleaseStringUTFChars(env,message,text);
    }
}
JNIEXPORT void JNICALL Java_io_tungo_vpn_TunGoVpnService_nativeStop(JNIEnv *env,jobject self){
    (void)self;
    TungoAndroidStop();
    pthread_mutex_lock(&service_lock);
    if(service){(*env)->DeleteGlobalRef(env,service);service=NULL;}
    pthread_mutex_unlock(&service_lock);
}
JNIEXPORT jboolean JNICALL Java_io_tungo_vpn_TunGoVpnService_nativeRestore(JNIEnv *env,jobject self){
    (void)env;(void)self;
    return TungoAndroidRestore()?JNI_TRUE:JNI_FALSE;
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
JNIEXPORT void JNICALL Java_io_tungo_vpn_TunGoVpnService_nativePlatformReady(JNIEnv *env,jobject self,jboolean ok){
    (void)env;(void)self;TungoAndroidPlatformReady(ok);
}
int platform_initialize(void){
    int attached;JNIEnv *env=environment(&attached);if(!env)return 0;
    int ok=(*env)->CallBooleanMethod(env,service,initialize_platform);
    if((*env)->ExceptionCheck(env)){(*env)->ExceptionClear(env);ok=0;}
    if(attached)(*vm)->DetachCurrentThread(vm);
    return ok;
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
