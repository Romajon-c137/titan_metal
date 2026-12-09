CREATE TABLE IF NOT EXISTS staff_accounts (
  extension varchar(20) NOT NULL PRIMARY KEY,
  password_hash varchar(255) NOT NULL,
  enabled tinyint NOT NULL DEFAULT 1
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS staff_contacts (
  phone varchar(16) CHARACTER SET ascii COLLATE ascii_bin NOT NULL PRIMARY KEY,
  name varchar(80) NOT NULL,
  KEY (name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS staff_login_failures (
  id bigint unsigned NOT NULL AUTO_INCREMENT PRIMARY KEY,
  ip varchar(45) NOT NULL,
  attempted_at timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY (ip, attempted_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
