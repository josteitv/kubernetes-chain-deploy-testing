# One Dockerfile for all three services. Build after `mvn -B verify`, from the
# apps/ folder, choosing the module:
#   docker build --build-arg MODULE=service-a --build-arg VERSION=1.2.0 -t service-a:1.2.0 .
#
# The jar is built by Maven outside Docker (in CI, once for all modules) and
# only copied in here; that keeps the image build fast and the image small.

# JRE only: no compiler or build tools in the runtime image.
FROM eclipse-temurin:25-jre

# Which module to package: service-a, service-b or service-c.
ARG MODULE
# Image version; the services report it in /api/chain, so you can see which
# release (and slot) answered.
ARG VERSION=dev

WORKDIR /app
COPY ${MODULE}/target/${MODULE}.jar app.jar

# MaxRAMPercentage: size the heap from the container's memory limit instead
# of the node's memory; 70% leaves room for metaspace, threads and buffers.
# ExitOnOutOfMemoryError: let Kubernetes restart the container instead of it
# running on in a broken state.
ENV APP_VERSION=${VERSION} \
    JAVA_TOOL_OPTIONS="-XX:MaxRAMPercentage=70 -XX:+ExitOnOutOfMemoryError"

# Don't run as root. A numeric UID works without creating a user and lets
# Kubernetes verify runAsNonRoot.
USER 10001

ENTRYPOINT ["java", "-jar", "/app/app.jar"]
