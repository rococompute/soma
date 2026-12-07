/* Access-control regression. stdin contains the other fixture guest's CDP URI. */
#include <arpa/inet.h>
#include <errno.h>
#include <stdio.h>
#include <sys/socket.h>
#include <unistd.h>

int main(void)
{
    char host[16];
    unsigned port;
    if (scanf("ws://%15[0-9.]:%u", host, &port) != 2 || !port || port > 65535)
        return 2;
    struct sockaddr_in dst = {.sin_family = AF_INET, .sin_port = htons(port)};
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0 || inet_pton(AF_INET, host, &dst.sin_addr) != 1)
        return 2;
    alarm(10);
    int result = connect(fd, (struct sockaddr *)&dst, sizeof(dst));
    int error = errno;
    close(fd);
    if (result == 0 || (error != EACCES && error != EPERM &&
                       error != ENETUNREACH && error != EHOSTUNREACH && error != ETIMEDOUT)) {
        fprintf(stderr, "unexpected peer connect result %d, errno %d\n", result, error);
        return 1;
    }
    puts("peer browser denied");
    return 0;
}
