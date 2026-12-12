package com.wanyue.trip;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.lang.annotation.Annotation;
import java.util.HashSet;
import java.util.Set;
import javax.sql.DataSource;
import org.flywaydb.core.Flyway;
import org.junit.jupiter.api.Test;
import org.springframework.context.annotation.ClassPathScanningCandidateComponentProvider;
import org.springframework.core.env.StandardEnvironment;
import org.springframework.core.type.filter.AnnotationTypeFilter;
import org.springframework.jdbc.core.JdbcOperations;
import org.springframework.stereotype.Repository;
import org.springframework.stereotype.Service;
import org.springframework.web.bind.annotation.RestController;

class MvcArchitectureTest {
    @Test
    void controllersOnlyUseApplicationServicesAndServicesDoNotOwnPersistenceClients() throws ClassNotFoundException {
        var controllers = classesWith(RestController.class);
        var services = classesWith(Service.class);
        assertTrue(controllers.contains(FoundationController.class) && controllers.contains(PocController.class));
        assertTrue(controllers.stream().anyMatch(type -> type.getSimpleName().equals("ConversationController")));
        for (Class<?> controller : controllers) {
            for (var field : controller.getDeclaredFields()) {
                Class<?> dependency = field.getType();
                assertFalse(databaseClient(dependency), controller.getName() + " owns " + dependency.getName());
                if (dependency.getPackageName().startsWith("com.wanyue.trip")) {
                    assertTrue(dependency.isAnnotationPresent(Service.class),
                        controller.getName() + " depends directly on " + dependency.getName());
                }
            }
        }
        for (Class<?> service : services) {
            for (var field : service.getDeclaredFields()) {
                assertFalse(databaseClient(field.getType()), service.getName() + " owns " + field.getType().getName());
            }
        }
        for (Class<?> repository : classesWith(Repository.class)) {
            for (var field : repository.getDeclaredFields()) {
                assertFalse(field.getType().isAnnotationPresent(Service.class),
                    repository.getName() + " depends on " + field.getType().getName());
            }
        }
    }

    private boolean databaseClient(Class<?> type) {
        return JdbcOperations.class.isAssignableFrom(type)
            || DataSource.class.isAssignableFrom(type)
            || Flyway.class.isAssignableFrom(type);
    }

    private Set<Class<?>> classesWith(Class<? extends Annotation> annotation) throws ClassNotFoundException {
        Set<Class<?>> components = new HashSet<>();
        for (String profile : Set.of("auth", "poc")) {
            var environment = new StandardEnvironment();
            environment.setActiveProfiles(profile);
            var scanner = new ClassPathScanningCandidateComponentProvider(false, environment);
            scanner.addIncludeFilter(new AnnotationTypeFilter(annotation));
            for (var candidate : scanner.findCandidateComponents("com.wanyue.trip")) {
                components.add(Class.forName(candidate.getBeanClassName()));
            }
        }
        return components;
    }
}
