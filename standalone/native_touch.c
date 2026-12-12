/* Minimal evdev tap reader for the PW3 full-screen calendar. */
#include <ctype.h>
#include <dirent.h>
#include <fcntl.h>
#include <linux/input.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/select.h>
#include <unistd.h>

static int contains(const char *s, const char *needle) {
    char lower[128]; size_t i;
    for (i=0; i<sizeof(lower)-1 && s[i]; ++i) lower[i]=(char)tolower((unsigned char)s[i]);
    lower[i]=0;
    return strstr(lower, needle)!=NULL;
}

static int open_touch(void) {
    DIR *dir=opendir("/dev/input");
    struct dirent *entry;
    int fallback=-1, chosen=-1;
    if (!dir) return -1;
    while ((entry=readdir(dir))) {
        if (strncmp(entry->d_name,"event",5)) continue;
        char path[128], name[128]={0};
        struct input_absinfo abs={0};
        snprintf(path,sizeof(path),"/dev/input/%s",entry->d_name);
        int fd=open(path,O_RDONLY);
        if (fd<0) continue;
        if (ioctl(fd,EVIOCGNAME(sizeof(name)),name)<0) name[0]=0;
        if (contains(name,"touch") || contains(name,"zforce") || contains(name,"cyttsp")) {
            chosen=fd;
            break;
        }
        if (fallback<0 && ioctl(fd,EVIOCGABS(ABS_MT_POSITION_X),&abs)==0) fallback=fd;
        else close(fd);
    }
    closedir(dir);
    if (chosen>=0 && fallback>=0 && chosen!=fallback) close(fallback);
    return chosen>=0?chosen:fallback;
}

int main(int argc, char **argv) {
    int fd=open_touch();
    if (fd<0) {perror("touch device"); return 1;}
    if (ioctl(fd,EVIOCGRAB,1)<0) {perror("touch grab"); close(fd); return 1;}
    if (argc>1 && strcmp(argv[1],"--probe")==0) {
        ioctl(fd,EVIOCGRAB,0);
        close(fd);
        return 0;
    }
    struct input_absinfo ax={0},ay={0};
    int xcode=ABS_MT_POSITION_X,ycode=ABS_MT_POSITION_Y;
    if (ioctl(fd,EVIOCGABS(xcode),&ax)<0 || ioctl(fd,EVIOCGABS(ycode),&ay)<0) {
        xcode=ABS_X; ycode=ABS_Y;
        ioctl(fd,EVIOCGABS(xcode),&ax);
        ioctl(fd,EVIOCGABS(ycode),&ay);
    }
    int x=-1,y=-1,release=0,reported=0;
    struct input_event e;
    for (;;) {
        fd_set readfds;
        struct timeval timeout={900,0};
        FD_ZERO(&readfds);
        FD_SET(fd,&readfds);
        int ready=select(fd+1,&readfds,NULL,NULL,&timeout);
        if (ready==0) {puts("0 0"); fflush(stdout); continue;}
        if (ready<0 || read(fd,&e,sizeof(e))!=(ssize_t)sizeof(e)) break;
        if (e.type==EV_ABS) {
            if (e.code==xcode) x=e.value;
            else if (e.code==ycode) y=e.value;
            else if (e.code==ABS_MT_TRACKING_ID) {
                if (e.value<0) release=1;
                else {x=-1;y=-1;reported=0;}
            }
        } else if (e.type==EV_KEY && e.code==BTN_TOUCH) {
            if (!e.value) release=1;
            else reported=0;
        } else if (e.type==EV_SYN && e.code==SYN_REPORT && release) {
            if (!reported && x>=0 && y>=0) {
                int sx=ax.maximum>ax.minimum?(x-ax.minimum)*1072/(ax.maximum-ax.minimum):x;
                int sy=ay.maximum>ay.minimum?(y-ay.minimum)*1448/(ay.maximum-ay.minimum):y;
                printf("%d %d\n",sx,sy);
                fflush(stdout);
                reported=1;
            }
            release=0;
        }
    }
    ioctl(fd,EVIOCGRAB,0);
    close(fd);
    return 0;
}
