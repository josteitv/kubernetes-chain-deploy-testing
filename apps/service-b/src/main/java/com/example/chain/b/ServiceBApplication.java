package com.example.chain.b;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.context.properties.ConfigurationPropertiesScan;

/**
 * service-b: Middle of the chain. Called by service-a in the same pod; calls service-c.
 *
 * <p>Scans all of com.example.chain, so the shared beans from chain-common (DataService,
 * DataWarmup, ChainInfo, WarmupProperties) are picked up.
 */
@SpringBootApplication(scanBasePackages = "com.example.chain")
@ConfigurationPropertiesScan("com.example.chain")
public class ServiceBApplication {

    public static void main(String[] args) {
        SpringApplication.run(ServiceBApplication.class, args);
    }
}
