#include "CMacScan.h"
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <dirent.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#ifdef __APPLE__
#include <sys/attr.h>
#include <sys/mount.h>
#include <stdio.h>
#include <sys/vnode.h>
#endif
static int append(MSList *l, const char *name, MSItem item) {
 if(l->count==l->capacity){size_t c=l->capacity?l->capacity*2:64;void*p=realloc(l->items,c*sizeof(MSItem));if(!p){l->error=ENOMEM;return 0;}l->items=p;l->capacity=c;}
 item.name=strdup(name);if(!item.name){l->error=ENOMEM;return 0;}l->items[l->count++]=item;return 1;
}
void ms_free(MSList*l){for(size_t i=0;i<l->count;i++)free(l->items[i].name);free(l->items);memset(l,0,sizeof(*l));}
uint64_t ms_device(const char*p){struct stat s;return lstat(p,&s)==0?(uint64_t)s.st_dev:UINT64_MAX;}
// Attribute the allocation of fully shared data streams evenly across their
// filesystem-reported references. Partial clones and snapshots are not fully
// observable through this API; unsupported metadata retains ordinary allocation.
static int64_t apportioned(int64_t bytes,uint32_t refs){
 return bytes>0 && refs>1 ? bytes/refs : bytes;
}
int ms_is_apfs(const char *path){
#ifdef __APPLE__
 struct statfs fs;return statfs(path,&fs)==0 && strcmp(fs.f_fstypename,"apfs")==0;
#else
 return 0;
#endif
}
int64_t ms_accounted_size(const char *path,int64_t allocated){
#ifdef __APPLE__
 if(allocated<=0)return allocated;
 struct attrlist a={0};a.bitmapcount=ATTR_BIT_MAP_COUNT;
 a.commonattr=ATTR_CMN_RETURNED_ATTRS;a.forkattr=ATTR_CMNEXT_CLONE_REFCNT;
 unsigned char b[64]={0};uint32_t len=0,refs=0;attribute_set_t ret;
 if(getattrlist(path,&a,b,sizeof(b),FSOPT_ATTR_CMN_EXTENDED|FSOPT_NOFOLLOW)!=0)return allocated;
 memcpy(&len,b,4);
 if(len<4+sizeof(ret)+sizeof(refs)||len>sizeof(b))return allocated;
 memcpy(&ret,b+4,sizeof(ret));if(!(ret.forkattr&ATTR_CMNEXT_CLONE_REFCNT))return allocated;
 memcpy(&refs,b+4+sizeof(ret),sizeof(refs));return apportioned(allocated,refs);
#else
 return allocated;
#endif
}
static MSItem statitem(int fd,const char*n,uint64_t device,const char*parent,int apfs){
 MSItem x={0};struct stat s;if(fstatat(fd,n,&s,AT_SYMLINK_NOFOLLOW)){x.error=errno;return x;}
 if((uint64_t)s.st_dev!=device){x.kind=3;return x;}
 if(S_ISDIR(s.st_mode))x.kind=2;else if(S_ISREG(s.st_mode)){x.kind=1;x.logical=s.st_size;x.allocated=(int64_t)s.st_blocks*512;x.inode=s.st_ino;x.links=s.st_nlink;x.mode=s.st_mode;
#ifdef __APPLE__
 if(apfs && x.allocated>0){size_t len=strlen(parent)+strlen(n)+2;char *path=malloc(len);if(path){snprintf(path,len,"%s/%s",parent,n);x.allocated=ms_accounted_size(path,x.allocated);free(path);}}
#endif
 }return x;
}
static MSList posixlist(const char*p,uint64_t device, MSCancel cancel, void*ctx){
 MSList l={0};l.fallback=1;int fd=open(p,O_RDONLY|O_DIRECTORY|O_NOFOLLOW);if(fd<0){l.error=errno;return l;}
 struct stat ds;if(fstat(fd,&ds)){l.error=errno;close(fd);return l;}if((uint64_t)ds.st_dev!=device){l.error=EXDEV;close(fd);return l;}
 int apfs=ms_is_apfs(p);DIR*d=fdopendir(fd);if(!d){l.error=errno;close(fd);return l;}
 for(;;){if(cancel&&cancel(ctx)){l.error=ECANCELED;break;}errno=0;struct dirent*e=readdir(d);if(!e){l.error=errno;break;}if(!strcmp(e->d_name,".")||!strcmp(e->d_name,".."))continue;MSItem x=statitem(fd,e->d_name,device,p,apfs);if((x.kind||x.error)&&!append(&l,e->d_name,x))break;}closedir(d);return l;
}
MSList ms_list_cancel(const char*p,uint64_t device,int force_posix, MSCancel cancel, void*ctx){
#ifdef __APPLE__
 if(!force_posix){
 MSList l={0};int fd=open(p,O_RDONLY|O_DIRECTORY|O_NOFOLLOW);if(fd<0){l.error=errno;return l;}
 struct stat ds;if(fstat(fd,&ds)){l.error=errno;close(fd);return l;}if((uint64_t)ds.st_dev!=device){l.error=EXDEV;close(fd);return l;}
 int apfs=ms_is_apfs(p);
 struct attrlist a={0};a.bitmapcount=ATTR_BIT_MAP_COUNT;a.commonattr=ATTR_CMN_RETURNED_ATTRS|ATTR_CMN_NAME|ATTR_CMN_OBJTYPE|ATTR_CMN_ACCESSMASK|ATTR_CMN_ERROR;a.fileattr=ATTR_FILE_LINKCOUNT|ATTR_FILE_ALLOCSIZE|ATTR_FILE_DATALENGTH;
 if(apfs)a.forkattr=ATTR_CMNEXT_CLONE_REFCNT;
 size_t cap=128*1024;unsigned char*b=malloc(cap);if(!b){close(fd);l.error=ENOMEM;return l;}
 int bad=0;
 for(;;){if(cancel&&cancel(ctx)){l.error=ECANCELED;break;}int n=getattrlistbulk(fd,&a,b,cap,apfs?FSOPT_ATTR_CMN_EXTENDED:0);if(n<0){bad=1;break;}if(!n)break;unsigned char*r=b;
 for(int i=0;i<n;i++){
  if((i&63)==0&&cancel&&cancel(ctx)){l.error=ECANCELED;break;}
  uint32_t len=0,err=0,kind=0,links=0,mode=0;attribute_set_t ret;attrreference_t name;int64_t alloc=0,logical=0;
  if((size_t)(r-b)+4>cap){bad=1;break;}memcpy(&len,r,4);if(len<4+sizeof(ret)||(size_t)(r-b)+len>cap){bad=1;break;}
  unsigned char*q=r+4,*end=r+len;memcpy(&ret,q,sizeof(ret));q+=sizeof(ret);
  #define READ(v) do{if((size_t)(end-q)<sizeof(v)){bad=1;goto recorddone;}memcpy(&(v),q,sizeof(v));q+=sizeof(v);}while(0)
  if(ret.commonattr&ATTR_CMN_ERROR){READ(err);}
  if(!(ret.commonattr&ATTR_CMN_NAME)){bad=1;goto recorddone;}
  unsigned char*ref=q;READ(name);
  {int64_t offset=(int64_t)(ref-r)+name.attr_dataoffset;if(offset<0||offset>=len||name.attr_length==0||name.attr_length>(uint64_t)(len-offset)||!memchr(r+offset,0,name.attr_length)){bad=1;goto recorddone;}
  char*nm=(char*)r+offset;MSItem x={0};
  if(ret.commonattr&ATTR_CMN_OBJTYPE){READ(kind);}
  if(ret.commonattr&ATTR_CMN_ACCESSMASK){READ(mode);}
  if(err||!(ret.commonattr&ATTR_CMN_OBJTYPE)||kind==VDIR){x=statitem(fd,nm,device,p,apfs);}
  else if(kind==VREG){
   if((ret.fileattr&a.fileattr)!=a.fileattr || !(ret.commonattr&ATTR_CMN_ACCESSMASK)){x=statitem(fd,nm,device,p,apfs);}
   else{READ(links);READ(alloc);READ(logical);if(links!=1||alloc<0||logical<0)x=statitem(fd,nm,device,p,apfs);else{
    uint32_t refs=0;
    if(apfs && (ret.forkattr&ATTR_CMNEXT_CLONE_REFCNT)){READ(refs);}
    if(apfs && !(ret.forkattr&ATTR_CMNEXT_CLONE_REFCNT))x=statitem(fd,nm,device,p,apfs);
    else{x.kind=1;x.links=1;x.logical=logical;x.allocated=apportioned(alloc,refs);x.mode=mode;}
   }}
  }
  if((x.kind||x.error)&&!append(&l,nm,x)){bad=1;goto recorddone;}}
 recorddone:
  #undef READ
  if(bad)break;r=end;
 }
 if(bad||l.error==ECANCELED)break;
 }
 free(b);close(fd);if(!bad)return l;ms_free(&l);
 }
#endif
 return posixlist(p,device,cancel,ctx);
}

MSList ms_list(const char*p,uint64_t device,int force_posix){return ms_list_cancel(p,device,force_posix,NULL,NULL);}

int64_t ms_private_size(const char *path) {
#ifdef __APPLE__
 struct stat st;
 if(lstat(path,&st)!=0 || !S_ISREG(st.st_mode)) return -1;
 if(st.st_nlink>1) return 0;
 struct attrlist a={0};a.bitmapcount=ATTR_BIT_MAP_COUNT;
 a.commonattr=ATTR_CMN_RETURNED_ATTRS;a.forkattr=ATTR_CMNEXT_PRIVATESIZE;
 unsigned char buffer[128]={0};
 if(getattrlist(path,&a,buffer,sizeof(buffer),FSOPT_ATTR_CMN_EXTENDED|FSOPT_NOFOLLOW)!=0)return -1;
 uint32_t size;attribute_set_t returned;int64_t bytes;
 memcpy(&size,buffer,4);
 if(size<4+sizeof(returned)+sizeof(bytes)||size>sizeof(buffer))return -1;
 memcpy(&returned,buffer+4,sizeof(returned));
 if(!(returned.forkattr&ATTR_CMNEXT_PRIVATESIZE))return -1;
 memcpy(&bytes,buffer+4+sizeof(returned),sizeof(bytes));
 return bytes>=0?bytes:-1;
#else
 return -1;
#endif
}

// Strict UTF-8 prefix validation, accepting only text characters and a partial
// multibyte sequence at the edge of the bounded 512-byte read.
static int ms_text_prefix(const unsigned char *b, size_t n) {
 if(n<16)return 0;
 size_t i=0;
 while(i<n){
  unsigned char c=b[i++];
  if(c<0x80){if(c!=9 && c!=10 && c!=13 && (c<32 || c==127))return 0;continue;}
  unsigned int cp=0;size_t count=0;unsigned int minimum=0;
  if(c>=0xc2 && c<=0xdf){cp=c&31;count=1;minimum=0x80;}
  else if(c>=0xe0 && c<=0xef){cp=c&15;count=2;minimum=0x800;}
  else if(c>=0xf0 && c<=0xf4){cp=c&7;count=3;minimum=0x10000;}
  else return 0;
  if(n-i<count){if(n!=512)return 0;for(;i<n;i++)if((b[i]&0xc0)!=0x80)return 0;return 1;}
  for(size_t j=0;j<count;j++){unsigned char d=b[i++];if((d&0xc0)!=0x80)return 0;cp=(cp<<6)|(d&63);}
  if(cp<minimum || cp>0x10ffff || (cp>=0xd800 && cp<=0xdfff) || (cp>=0x80 && cp<=0x9f))return 0;
 }
 return 1;
}

// Compare the opened object to the original metadata snapshot, including
// change time (not only mtime) to detect replacements or concurrent writes.
static int ms_same_regular(const struct stat *a,const struct stat *b) {
 if(!S_ISREG(a->st_mode)||!S_ISREG(b->st_mode)||
    a->st_dev!=b->st_dev||a->st_ino!=b->st_ino||a->st_size!=b->st_size||
    a->st_mode!=b->st_mode||a->st_nlink!=b->st_nlink||
    a->st_uid!=b->st_uid||a->st_gid!=b->st_gid)return 0;
#ifdef __APPLE__
 if(a->st_mtimespec.tv_sec!=b->st_mtimespec.tv_sec||a->st_mtimespec.tv_nsec!=b->st_mtimespec.tv_nsec||
    a->st_ctimespec.tv_sec!=b->st_ctimespec.tv_sec||a->st_ctimespec.tv_nsec!=b->st_ctimespec.tv_nsec||
    a->st_birthtimespec.tv_sec!=b->st_birthtimespec.tv_sec||a->st_birthtimespec.tv_nsec!=b->st_birthtimespec.tv_nsec||
    a->st_gen!=b->st_gen||a->st_flags!=b->st_flags)return 0;
#else
 if(a->st_mtim.tv_sec!=b->st_mtim.tv_sec||a->st_mtim.tv_nsec!=b->st_mtim.tv_nsec||
    a->st_ctim.tv_sec!=b->st_ctim.tv_sec||a->st_ctim.tv_nsec!=b->st_ctim.tv_nsec)return 0;
#endif
#ifdef SF_DATALESS
 if((a->st_flags|b->st_flags)&SF_DATALESS)return 0;
#endif
 return 1;
}

// Bounded, read-only identification. The initial lstat avoids opening known
// non-regular files; it is NOT authorization to read. A hostile rename can
// still race open itself on macOS, where there is no regular-file-only flag.
// O_NOFOLLOW and O_NONBLOCK limit that window; O_NOCTTY prevents acquiring
// a terminal. All content reads use the verified descriptor, never the path.
// The Swift caller also disables dataless materialization.
int ms_detect_type_checked(const char *path,const struct stat *expected) {
 struct stat before,opened,finished;
 if(lstat(path,&before)!=0||!S_ISREG(before.st_mode))return -1;
 if(expected&&!ms_same_regular(expected,&before))return -1;
#ifdef SF_DATALESS
 if(before.st_flags&SF_DATALESS)return -1;
#endif
 int fd=open(path,O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_NOCTTY|O_CLOEXEC);
 if(fd<0)return -1;
 if(fstat(fd,&opened)!=0||!ms_same_regular(&before,&opened)){close(fd);return -1;}
 unsigned char b[512];ssize_t n=pread(fd,b,sizeof(b),0);
 int stable=fstat(fd,&finished)==0&&ms_same_regular(&opened,&finished);
 close(fd);
 if(!stable)return -1;
 if(n<0)return -1;
 if(n==0)return 1;
 #define HAS(sig,len) (n>=(len)&&memcmp(b,(sig),(len))==0)
 if(HAS("SQLite format 3\0",16))return 2;
 if(HAS("%PDF-",5))return 3;
 if(HAS("\x89PNG\r\n\x1a\n",8))return 4;
 if(HAS("\xff\xd8\xff",3))return 5;
 if(HAS("GIF87a",6)||HAS("GIF89a",6))return 6;
 if(HAS("PK\x03\x04",4)||HAS("PK\x05\x06",4)||HAS("PK\x07\x08",4))return 7;
 if(HAS("\x1f\x8b",2))return 8;
 if(HAS("#!",2))return 9;
 if(HAS("bplist00",8))return 10;
 if(HAS("\xfe\xed\xfa\xce",4)||HAS("\xce\xfa\xed\xfe",4)||HAS("\xfe\xed\xfa\xcf",4)||HAS("\xcf\xfa\xed\xfe",4))return 11;
 // Big-endian universal Mach-O and Java classes share CAFEBABE.
 // The next word is the fat architecture count, or Java minor/major version.
 if(HAS("\xca\xfe\xba\xbe",4)||HAS("\xca\xfe\xba\xbf",4)){
  if(n>=8 && b[4]==0 && b[5]==0 && b[6]==0 && b[7]>0 && b[7]<=32)return 11;
  if(n>=10 && b[3]==0xbe && b[6]==0 && b[7]>=45 && b[7]<=100)return 32;
  return 12;
 }
 if(HAS("\xca\xfe\xda\xda",4)||HAS("\xda\xda\xfe\xca",4))return 30;
 if(HAS("dyld_v1",7))return 31;
 if(HAS("\x7f""ELF",4))return 13;
 if(HAS("BZh",3))return 14;
 if(HAS("\xfd""7zXZ\0",6))return 15;
 if(n>=262 && memcmp(b+257,"ustar",5)==0)return 16;
 if(HAS("RIFF",4)&&n>=12){if(!memcmp(b+8,"WEBP",4))return 17;if(!memcmp(b+8,"WAVE",4))return 18;}
 if(n>=12&&!memcmp(b+4,"ftyp",4))return 19;
 if(HAS("OggS",4))return 20;
 if(HAS("fLaC",4))return 21;
 if(HAS("ID3",3))return 22;
 if(HAS("7z\xbc\xaf\x27\x1c",6))return 23;
 if(HAS("\x28\xb5\x2f\xfd",4))return 24;
 if(HAS("Rar!\x1a\x07",6))return 25;
 if(HAS("PACK",4))return 26;
 if(HAS("wOFF",4)||HAS("wOF2",4)||HAS("OTTO",4)||HAS("\x00\x01\x00\x00",4))return 27;
 if(HAS("<?xml",5))return 28;
 if(HAS("\x37\x7f\x06\x82",4)||HAS("\x37\x7f\x06\x83",4))return 33;
 if(HAS("\xd9\xd5\x05\xf9\x20\xa1\x63\xd7",8))return 34;
 if(HAS("II\x2a\0",4)||HAS("MM\0\x2a",4)||HAS("II\x2b\0",4)||HAS("MM\0\x2b",4))return 35;
 if(HAS("\0asm\x01\0\0\0",8))return 36;
 if(HAS("!<arch>\n",8)||HAS("!<thin>\n",8))return 37;
 if(HAS("8BPS\0\x01",6)||HAS("8BPS\0\x02",6))return 38;
 if(HAS("PAR1",4)&&n>=16)return 39;
 if(HAS("\x93NUMPY",6))return 40;
 if(HAS("\x89HDF\r\n\x1a\n",8))return 41;
 if(HAS("\0\0\0\x0cjP  \r\n\x87\n",12))return 42;
 if(HAS("BM",2)&&n>=26&&b[6]==0&&b[7]==0&&b[8]==0&&b[9]==0&&
    (b[14]==12||b[14]==40||b[14]==52||b[14]==56||b[14]==108||b[14]==124)&&b[15]==0&&b[16]==0&&b[17]==0)return 43;
 if(HAS("GGUF",4))return 44;
 if(HAS("CDF\x01",4)||HAS("CDF\x02",4)||HAS("CDF\x05",4))return 45;
 if(HAS("SIMPLE  = ",10)&&n>=80&&b[29]=='T')return 46;
 if(HAS("LZIP",4)&&n>=6&&b[4]==1)return 47;
 if(HAS("\x04\x22\x4d\x18",4)&&n>=7)return 48;
 if(HAS("MThd\0\0\0\x06",8)&&n>=14)return 49;
 if(HAS("BLENDER",7)&&n>=12&&(b[7]=='_'||b[7]=='-')&&(b[8]=='v'||b[8]=='V'))return 50;
 if(ms_text_prefix(b,(size_t)n))return 29;
 return 0;
 #undef HAS
}

int ms_detect_type(const char *path){return ms_detect_type_checked(path,NULL);}
