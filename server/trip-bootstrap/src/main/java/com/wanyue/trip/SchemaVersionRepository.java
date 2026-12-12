package com.wanyue.trip;

import org.flywaydb.core.Flyway;
import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Repository;

@Repository
@Profile("!poc")
class SchemaVersionRepository {
    private final Flyway flyway;

    SchemaVersionRepository(Flyway flyway) {
        this.flyway = flyway;
    }

    String currentVersion() {
        return flyway.info().current().getVersion().getVersion();
    }
}
