#!/bin/sh

# Usage:
# bash scripts/runserver.sh [param]...
# * param: service name (account|gateway|gateway-http)

for var in "$@"
do
  PID=`ps -ef | grep java | grep war | grep ${var%-http} | awk '{print $2}'`
  if [ -n "$PID" ]
  then
    echo "=====$var is running at" $PID
  else
    # ./gradlew build -p $var-service
    echo "=====$var isn't running====="
    if [ "$var" == "account" ]; then
        options="-Xmx128m -Djava.security.egd=file:/dev/./urandom"
    elif [ "$var" == "gateway-http" ]; then
        var=gateway
        options="-Xmx32m -Dreactor.netty.http.server.accessLogEnabled=true"
    elif [ "$var" == "gateway" ]; then
        options="-Xmx32m -Dreactor.netty.http.server.accessLogEnabled=true -Dspring.profiles.active=secure"
    else
	      options=""
    fi
    nohup java $options -XX:MaxMetaspaceSize=96m -XX:+UseSerialGC -XX:TieredStopAtLevel=1 -jar **/build/libs/$var-service*.war >/dev/null 2>&1 &
  fi
done
