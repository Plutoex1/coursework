\set ON_ERROR_STOP on
CREATE DATABASE nauchruki ENCODING 'UTF8' TEMPLATE template0;
\connect nauchruki
\ir create.sql
\ir triggers.sql
\ir functions.sql
\ir indexes.sql
